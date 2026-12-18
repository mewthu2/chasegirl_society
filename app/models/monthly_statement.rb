# Fechamento mensal de uma influenciadora.
#
# Ciclo: as entregas são do mês M. De 1 a 10 do mês M+1 a equipe faz a conferência;
# o pagamento é no dia 10. O mês é aprovado sozinho assim que as metas são cumpridas
# (comprovações aprovadas): renova o cupom (+1 uso na Shopify) e cria o "a pagar" do
# combinado, com vencimento no dia 10.
# Entrega parcial: o mês continua em aberto, mas o valor proporcional ao que já foi aprovado entra
# no "a pagar" (refresh_payable!). Nesse caso o cupom só é renovado manualmente.
class MonthlyStatement < ApplicationRecord
  REVIEW_DAYS = 10
  AUTO_APPROVAL_NOTE = "Aprovado automaticamente: metas cumpridas".freeze
  REVIEW_LABELS = { "open" => "Aguardando conferência", "approved" => "Aprovado", "rejected" => "Reprovado" }.freeze
  PAYMENT_LABELS = { "open" => "A pagar", "paid" => "Pago" }.freeze
  COUPON_LABELS = {
    "none" => "Não renovado", "done" => "Renovado (+1 uso)", "error" => "Falha na Shopify", "skipped" => "Sem cupom"
  }.freeze

  belongs_to :influencer
  belongs_to :paid_by, class_name: "User", optional: true
  belongs_to :reviewed_by, class_name: "User", optional: true

  validates :month, presence: true, uniqueness: { scope: :influencer_id }
  validates :amount_payable, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  scope :for_month, ->(month) { where(month: month.to_date.beginning_of_month) }
  scope :approved, -> { where(review_status: "approved") }
  scope :payable, -> { where(review_status: %w[approved open], payment_status: "open").where("amount_payable > 0") }
  scope :paid, -> { where(payment_status: "paid") }

  # ---- Calendário -----------------------------------------------------------

  def self.review_start(month) = month.to_date.beginning_of_month.next_month
  def self.due_date(month) = review_start(month) + (REVIEW_DAYS - 1)

  # Mês que está (ou acabou de estar) em conferência: sempre o mês anterior ao atual.
  def self.review_month(today = Date.current) = today.beginning_of_month.prev_month

  def self.phase(month, today = Date.current)
    month = month.to_date.beginning_of_month
    return :running if today <= month.end_of_month
    return :review if today <= due_date(month)
    :closed
  end

  def review_start = self.class.review_start(month)
  def due_date = self.class.due_date(month)
  def phase(today = Date.current) = self.class.phase(month, today)

  # ---- Entregas ---------------------------------------------------------------

  def proofs = influencer.proofs.for_month(month)

  def delivered
    @delivered ||= proofs.approved.group(:kind).sum(:quantity)
  end

  def pending_counts
    @pending_counts ||= proofs.pending.group(:kind).sum(:quantity)
  end

  def delivered_for(kind) = delivered.fetch(kind.to_s, 0)
  def pending_for(kind) = pending_counts.fetch(kind.to_s, 0)
  def pending_total = pending_counts.values.sum
  def channel_met?(kind) = delivered_for(kind) >= influencer.goal_for(kind)

  def goal_met?
    influencer.channels.any? && influencer.channels.all? { channel_met?(_1) }
  end

  def any_delivered? = influencer.channels.any? { delivered_for(_1).positive? }

  # Valor proporcional: cada canal libera a sua fatia do combinado na proporção do que foi entregue
  # (2 de 4 stories = metade da fatia de Stories). Passar da meta não paga a mais.
  def amount_due
    influencer.channels.sum(0.to_d) do |kind|
      goal = influencer.goal_for(kind)
      (influencer.channel_value(kind) * [delivered_for(kind), goal].min / goal).round(2)
    end
  end

  def amount_contracted = influencer.channel_values.values.sum(0.to_d)

  # Valor que vale para o financeiro: o definido na aprovação ou o proporcional do parcial.
  def amount_to_pay = amount_payable.to_d

  # Mês em aberto com alguma entrega aprovada: tem valor proporcional a pagar.
  def partial? = review_open? && amount_payable.to_d.positive?

  # Recalcula o valor proporcional do mês em aberto. Aprovado, reprovado ou pago não muda.
  def refresh_payable!
    return if paid? || !review_open?
    @delivered = @pending_counts = nil
    influencer.reset_channel_cache!
    amount = amount_due
    update!(amount_payable: amount.positive? ? amount : nil, due_on: amount.positive? ? due_date : nil)
  end

  def progress_percent
    total = influencer.channels.sum { influencer.goal_for(_1) }
    return 0 if total.zero?
    done = influencer.channels.sum { [delivered_for(_1), influencer.goal_for(_1)].min }
    (done * 100.0 / total).round
  end

  # ---- Conferência ------------------------------------------------------------

  def approved? = review_status == "approved"
  def rejected? = review_status == "rejected"
  def review_open? = review_status == "open"
  def review_label = REVIEW_LABELS[review_status]

  def approve!(by:, amount: nil, renew_coupon: true, note: nil)
    raise ActiveRecord::RecordInvalid, self if paid?

    update!(review_status: "approved", reviewed_by: by, reviewed_at: Time.current, review_note: note.presence,
            amount_payable: amount.nil? ? amount_due : amount.to_d, due_on: due_date, payment_status: "open")
    increment_coupon! if renew_coupon
  end

  # Chamado ao aprovar uma comprovação: se ela fechou todas as metas do mês, aprova o mês.
  def auto_approve!(by:)
    return false unless review_open? && !paid? && goal_met?
    approve!(by:, note: AUTO_APPROVAL_NOTE)
    true
  end

  # Chamado quando uma comprovação aprovada deixa de contar (apagada, recusada ou reaberta): se o mês
  # tinha sido aprovado sozinho e as metas não fecham mais, volta para conferência e aceita novos envios.
  # Mês pago ou aprovado manualmente pela equipe não muda. O cupom já renovado continua "done",
  # então a nova aprovação não dá +1 uso de novo.
  def auto_reopen!
    return false unless approved? && !paid? && review_note == AUTO_APPROVAL_NOTE
    @delivered = @pending_counts = nil
    influencer.reset_channel_cache!
    return false if goal_met?
    reopen!
    true
  end

  def reject!(by:, note: nil)
    update!(review_status: "rejected", reviewed_by: by, reviewed_at: Time.current, review_note: note.presence,
            amount_payable: nil, due_on: nil)
  end

  # Volta para conferência: o a pagar passa a ser o proporcional às entregas aprovadas.
  # O uso já liberado no cupom não é desfeito na Shopify.
  def reopen!
    update!(review_status: "open", reviewed_by: nil, reviewed_at: nil, amount_payable: nil, due_on: nil)
    refresh_payable!
  end

  # ---- Pagamento ----------------------------------------------------------------

  def paid? = payment_status == "paid"
  def payment_label = approved? || partial? || paid? ? PAYMENT_LABELS[payment_status] : "—"

  def mark_paid!(by:, amount: nil, note: nil)
    update!(payment_status: "paid", paid_at: Time.current, paid_by: by,
            amount_paid: amount.presence || amount_payable, payment_note: note.presence || payment_note)
  end

  def mark_unpaid!
    update!(payment_status: "open", paid_at: nil, paid_by: nil, amount_paid: nil)
    refresh_payable!
  end

  # ---- Cupom ----------------------------------------------------------------------

  def coupon_label = COUPON_LABELS[coupon_status]
  def coupon_done? = coupon_status == "done"

  # +1 no limite de usos do cupom na Shopify — uma única vez por mês.
  def increment_coupon!
    return if coupon_done?
    if influencer.coupon_code.blank?
      update!(coupon_status: "skipped", coupon_error: "Influenciadora sem cupom cadastrado")
      return
    end

    with_lock do
      return if coupon_done?
      new_limit = ShopifyCoupon.new(influencer.coupon_code).increment_usage_limit!
      update!(coupon_status: "done", coupon_usage_limit: new_limit, coupon_incremented_at: Time.current, coupon_error: nil)
    end
  rescue ShopifyCoupon::Error => e
    update!(coupon_status: "error", coupon_error: e.message)
  end
end
