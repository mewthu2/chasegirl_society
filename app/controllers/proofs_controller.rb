class ProofsController < ApplicationController
  before_action :require_staff, only: %i[approve reject reopen]
  before_action :set_proof, only: %i[show edit update destroy approve reject reopen]

  def index
    scope = staff? ? Proof.all : current_user.influencer.proofs
    @status = params[:status].presence || (show_reviews? ? "pending" : "todas")
    scope = scope.where(status: @status) if Proof::STATUSES.include?(@status)
    scope = scope.where(kind: params[:kind]) if Influencer::CHANNELS.include?(params[:kind])
    scope = scope.for_month(selected_month) if params[:mes].present?
    scope = scope.where(influencer_id: params[:influencer_id]) if staff? && params[:influencer_id].present?
    @proofs = scope.includes(:influencer, :reviewed_by, images_attachments: :blob).recent.limit(200)
    counts = staff? ? Proof.all : current_user.influencer.proofs
    counts = counts.where(influencer_id: params[:influencer_id]) if staff? && params[:influencer_id].present?
    counts = counts.where(influencer_id: params[:influencer_id]) if influencer_preview?
    @counts = counts.group(:status).count
    @influencer_options = Influencer.order(:name).pluck(:name, :id) if staff?
  end

  def show; end

  def new
    influencer = default_influencer
    channels = influencer&.channels || Influencer::CHANNELS
    month = selected_month if params[:mes].present? && Proof.month_options(influencer, past: past_months?).include?(selected_month)
    @proof = Proof.new(influencer:, kind: params[:kind].presence_in(channels) || channels.first, month:, allow_past_months: past_months?)
  end

  def create
    @proof = Proof.new(proof_params)
    @proof.influencer = staff? ? Influencer.find_by(id: params.dig(:proof, :influencer_id)) : current_user.influencer
    @proof.submitted_by = current_user
    @proof.allow_past_months = past_months?
    if show_reviews? && params[:approve_now] == "1" && !%w[1 2 3 4 5].include?(params[:delivery_rating])
      @proof.errors.add(:base, "Escolha uma avaliação de 1 a 5 estrelas para aprovar.")
      return render :new, status: :unprocessable_entity
    end
    if @proof.save
      @proof.approve!(by: current_user, delivery_rating: params[:delivery_rating]) if show_reviews? && params[:approve_now] == "1"
      redirect_to after_save_path, notice: "Comprovação enviada! A equipe Chase vai conferir."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    redirect_to @proof, alert: "Só é possível editar comprovações em análise." unless editable?
  end

  def update
    return redirect_to(@proof, alert: "Só é possível editar comprovações em análise.") unless editable?

    @proof.images.attach(params[:proof][:images].compact_blank) if params.dig(:proof, :images).present?
    # O mês não muda na edição: trocar por aqui burlaria o prazo de envio.
    if @proof.update(proof_params.except(:images, :month))
      redirect_to @proof, notice: "Comprovação atualizada."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    return redirect_to(@proof, alert: "Comprovação já analisada não pode ser apagada.") unless editable?

    @proof.destroy
    redirect_to staff? ? proofs_path : portal_path, notice: "Comprovação apagada."
  end

  def approve
    return redirect_back(fallback_location: proofs_path, alert: "Escolha uma avaliação de 1 a 5 estrelas para aprovar.") unless %w[1 2 3 4 5].include?(params[:delivery_rating])
    month_approved = @proof.approve!(by: current_user, delivery_rating: params[:delivery_rating])
    redirect_back fallback_location: proofs_path, notice: approval_notice(month_approved)
  end

  def reject
    @proof.reject!(by: current_user, note: params[:review_note].presence || "Comprovação não aceita")
    redirect_back fallback_location: proofs_path, notice: "Comprovação recusada."
  end

  def reopen
    @proof.reopen!(by: current_user)
    redirect_back fallback_location: proofs_path, notice: "Comprovação voltou para análise."
  end

  private

  def set_proof
    @proof = staff? ? Proof.find(params[:id]) : current_user.influencer.proofs.find(params[:id])
  end

  def past_months? = current_user.can_submit_past_months?

  def editable? = staff? || @proof.pending?

  def default_influencer
    staff? ? Influencer.find_by(id: params[:influencer_id]) : current_user.influencer
  end

  def proof_params
    fields = [:kind, :month, :link]
    fields << :description if show_reviews?
    params.require(:proof).permit(*fields, images: [])
  end

  def after_save_path
    mes = @proof.month.strftime("%Y-%m")
    return portal_path(mes:) unless staff?
    case params[:return_to]
    when "portal" then portal_path(influencer_id: @proof.influencer_id, mes:)
    when "influencer" then influencer_path(@proof.influencer)
    else proofs_path
    end
  end

  def approval_notice(month_approved)
    return "Comprovação aprovada." unless month_approved
    statement = @proof.influencer.statement_for(@proof.month)
    msg = "Comprovação aprovada. #{@proof.influencer.name} cumpriu as metas de #{helpers.month_label(@proof.month)}: a pagar #{helpers.brl(statement.amount_payable)} em #{helpers.date_br(statement.due_on)}."
    msg + case statement.coupon_status
          when "done" then " Cupom renovado (limite #{statement.coupon_usage_limit})."
          when "error" then " Cupom NÃO renovado: #{statement.coupon_error}"
          else ""
          end
  end
end
