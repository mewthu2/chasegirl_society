# Entrega parcial passa a ir para o A pagar: calcula o valor dos meses em aberto que já têm entregas aprovadas.
class BackfillPartialPayables < ActiveRecord::Migration[8.1]
  def up
    MonthlyStatement.reset_column_information
    MonthlyStatement.where(review_status: "open", payment_status: "open").includes(:influencer).find_each(&:refresh_payable!)
  end

  def down
    execute "UPDATE monthly_statements SET amount_payable = NULL, due_on = NULL WHERE review_status = 'open' AND payment_status = 'open'"
  end
end
