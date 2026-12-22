class Proof < ApplicationRecord
  STATUSES = %w[pending approved rejected].freeze
  STATUS_LABELS = { "pending" => "Em análise", "approved" => "Aprovada", "rejected" => "Recusada" }.freeze
  MAX_IMAGES = 15
  MAX_PHOTO_SIZE = 25.megabytes
  MAX_VIDEO_SIZE = 100.megabytes

  # Envio direto do celular para o S3. Exige CORS no bucket; liga com DIRECT_UPLOADS=1.
  def self.direct_uploads? = ENV["DIRECT_UPLOADS"] == "1" || !Rails.env.production?
  # O que cada canal exige: Stories = print (story não tem link); Feed e TikTok = só o link.
  LINK_KINDS = %w[feed tiktok].freeze
  PHOTO_KINDS = %w[stories].freeze
  KIND_HINTS = { "feed" => "Post no feed ou Reels · link", "stories" => "Cada print = 1 story · envie vários de uma vez",
                 "tiktok" => "Vídeo no TikTok · link" }.freeze

  # Quantos meses para trás o Admin pode lançar, mesmo fora do prazo.
  PAST_MONTHS = 12

  # Ligado pelo controller quando quem envia é Admin: aceita meses anteriores fora do prazo.
  attr_accessor :allow_past_months

  belongs_to :influencer
  belongs_to :submitted_by, class_name: "User", optional: true
  belongs_to :reviewed_by, class_name: "User", optional: true
  has_many_attached :images

  before_validation :normalize_month

  validates :kind, inclusion: { in: Influencer::CHANNELS }
  validates :status, inclusion: { in: STATUSES }
  validates :delivery_rating, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 5 }, allow_nil: true
  validates :month, presence: true
  validates :link, presence: { message: "da publicação é obrigatório" }, if: :needs_link?
  validates :link, format: { with: %r{\Ahttps?://}i, message: "precisa começar com http:// ou https://" }, allow_blank: true
  validate :evidence_present
  validate :images_are_valid
  validate :channel_contracted
  validate :month_open, on: :create

  # Mantém o "a pagar" proporcional do mês em dia com as comprovações aprovadas.
  after_save :refresh_statements, if: -> { approved? || status_before_last_save == "approved" }
  after_destroy :refresh_statements, if: -> { approved? && !destroyed_by_association }

  scope :pending, -> { where(status: "pending") }
  scope :approved, -> { where(status: "approved") }
  scope :for_month, ->(month) { where(month: month.to_date.beginning_of_month) }
  scope :recent, -> { order(created_at: :desc) }

  def pending? = status == "pending"
  def approved? = status == "approved"
  def rejected? = status == "rejected"
  def status_label = STATUS_LABELS[status]
  def kind_label = Influencer.channel_label(kind)
  def needs_link? = LINK_KINDS.include?(kind)
  def needs_photo? = PHOTO_KINDS.include?(kind)
  def deliveries_label = "#{quantity} #{quantity == 1 ? 'entrega' : 'entregas'}"

  # Dá para enviar conteúdo do mês atual e, até o dia configurado do mês seguinte
  # (Setting.late_submission_day, no máximo 10), também do mês anterior. Mês já cumprido/aprovado
  # ou pago não recebe mais envios. Ex.: prazo dia 10 → em 05/12 dá para enviar novembro e dezembro.
  # Com past: true (Admin), vale também para os últimos PAST_MONTHS meses, sem prazo.
  def self.month_options(influencer, today: Date.current, past: false)
    current = today.beginning_of_month
    if past
      months = PAST_MONTHS.downto(0).map { current.months_ago(_1) }
    else
      months = [current]
      months.unshift(current.prev_month) if today <= submission_deadline(current.prev_month)
    end
    influencer ? months.reject { month_closed?(influencer, _1) } : months
  end

  # Último dia para enviar comprovações de um mês.
  def self.submission_deadline(month, late_day: Setting.late_submission_day)
    month = month.to_date.beginning_of_month
    late_day.to_i.positive? ? month.next_month + (late_day.to_i - 1) : month.end_of_month
  end

  def self.month_closed?(influencer, month)
    influencer.monthly_statements.find_by(month: month.to_date.beginning_of_month)&.then { _1.approved? || _1.paid? } || false
  end

  # Se esta aprovação fechar as metas do mês, o mês é aprovado na hora (cupom + a pagar).
  def approve!(by:, delivery_rating: nil)
    review!("approved", by:, note: nil, delivery_rating:)
    influencer.statement_for(month).auto_approve!(by:)
  end

  def reject!(by:, note:)
    review!("rejected", by:, note:)
  end

  def reopen!(by:)
    review!("pending", by:, note: nil)
  end

  private

  def refresh_statements
    [month, month_before_last_save].compact.uniq.each do |m|
      statement = influencer.statement_for(m)
      statement.refresh_payable! unless statement.auto_reopen!
    end
  end

  def review!(new_status, by:, note:, delivery_rating: nil)
    update!(status: new_status, reviewed_by: new_status == "pending" ? nil : by,
            reviewed_at: new_status == "pending" ? nil : Time.current, review_note: note, delivery_rating:)
  end

  def normalize_month
    self.link = nil unless needs_link?
    self.link = link.to_s.strip.presence && (link.strip.match?(%r{\Ahttps?://}i) ? link.strip : "https://#{link.strip}")
    # Stories: cada print (ou vídeo) é um story entregue. Feed e TikTok: um envio = uma entrega.
    self.quantity = needs_photo? ? [images.size, 1].max : 1
    self.month = (month || posted_on || Date.current).to_date.beginning_of_month
  end

  def evidence_present
    errors.add(:images, "envie pelo menos uma foto/print da publicação") if needs_photo? && !images.attached?
  end

  def images_are_valid
    return unless images.attached?
    errors.add(:images, "máximo de #{MAX_IMAGES} arquivos por envio") if images.size > MAX_IMAGES
    images.each do |img|
      unless img.content_type.to_s.start_with?("image/", "video/")
        errors.add(:images, "#{img.filename} não é imagem nem vídeo")
      end
      video = img.content_type.to_s.start_with?("video/")
      limit = video ? MAX_VIDEO_SIZE : MAX_PHOTO_SIZE
      if img.byte_size.to_i > limit
        errors.add(:images, "#{img.filename} passa de #{limit / 1.megabyte} MB (limite para #{video ? 'vídeos' : 'fotos'})")
      end
    end
  end

  def month_open
    return unless influencer && month
    if self.class.month_closed?(influencer, month)
      errors.add(:base, "As metas de #{I18n.l(month, format: '%m/%Y')} já foram cumpridas ou o mês já foi pago; não dá para enviar mais comprovações desse mês")
    elsif month > Date.current.beginning_of_month
      errors.add(:base, "Ainda não dá para enviar conteúdo de #{I18n.l(month, format: '%m/%Y')}")
    elsif !self.class.month_options(influencer, past: allow_past_months).include?(month)
      errors.add(:base, "O prazo para enviar conteúdo de #{I18n.l(month, format: '%m/%Y')} terminou em #{I18n.l(self.class.submission_deadline(month), format: '%d/%m/%Y')}")
    end
  end

  def channel_contracted
    return unless influencer && kind
    errors.add(:kind, "não está no contrato desta influenciadora") unless influencer.channels.include?(kind)
  end
end
