require "csv"

# Financeiro. "A pagar" (Admin e Gerente) = meses aprovados ou com entrega parcial ainda não pagos, um mês de competência por vez
# (como a Conferência; padrão: o mês em conferência). Os de outros meses aparecem num aviso com o link.
# "Pagos" e registrar pagamento: só Admin.
class StatementsController < ApplicationController
  before_action :require_staff
  before_action :require_admin, only: %i[paid pay unpay]
  before_action :set_statement, only: %i[pay unpay]

  def index
    payable = MonthlyStatement.payable
    @statements = payable.for_month(selected_month).includes(:influencer, :reviewed_by).order(:due_on).to_a
    @other_months = payable.where.not(month: selected_month).group(:month).order(:month).count
    respond_to do |format|
      format.html
      format.csv { send_data to_csv(@statements), filename: "a-pagar-#{selected_month.strftime('%Y-%m')}.csv" }
    end
  end

  def paid
    @statements = MonthlyStatement.paid.includes(:influencer, :paid_by).order(paid_at: :desc).limit(300)
  end

  def pay
    amount = params[:amount].to_s.strip.presence
    amount = amount.delete(".").tr(",", ".").to_d if amount&.include?(",")
    @statement.mark_paid!(by: current_user, amount: amount&.to_d, note: params[:note])
    redirect_back fallback_location: statements_path, notice: "Pagamento de #{@statement.influencer.name} registrado."
  end

  def unpay
    @statement.mark_unpaid!
    redirect_back fallback_location: paid_statements_path, notice: "Pagamento desfeito: voltou para o A pagar."
  end

  private

  def set_statement = @statement = MonthlyStatement.find(params[:id])

  def default_month = MonthlyStatement.review_month

  def to_csv(statements)
    CSV.generate(col_sep: ";") do |csv|
      csv << ["Influenciadora", "Instagram", "Tipo da chave PIX", "Chave PIX", "Competência", "Vencimento", "Valor a pagar", "Situação", "Aprovado por", "Aprovado em"]
      statements.each do |s|
        i = s.influencer
        csv << [i.name, i.instagram, i.pix_key_type_label, i.pix_key, s.month.strftime("%m/%Y"), s.due_on&.strftime("%d/%m/%Y"),
                s.amount_payable.to_s("F").tr(".", ","), s.partial? ? "Parcial #{s.progress_percent}%" : "Cumpriu", s.reviewed_by&.display_name, s.reviewed_at&.strftime("%d/%m/%Y")]
      end
    end
  end
end
