# Configurações gerais (chave/valor). Só o Admin altera, em Configurações > Prazos.
class Setting < ApplicationRecord
  # Até que dia do mês seguinte ainda dá para enviar entregas do mês anterior.
  # 0 = só o mês atual. Máximo 10: no dia 10 o mês é pago, então o prazo não passa disso.
  LATE_SUBMISSION_MAX_DAY = MonthlyStatement::REVIEW_DAYS
  LATE_SUBMISSION_DEFAULT_DAY = 10

  validates :key, presence: true, uniqueness: true

  def self.late_submission_day
    value = find_by(key: "late_submission_day")&.value
    value.nil? ? LATE_SUBMISSION_DEFAULT_DAY : value.to_i.clamp(0, LATE_SUBMISSION_MAX_DAY)
  end

  def self.late_submission_day=(day)
    day = Integer(day.to_s, exception: false)
    unless day && day.between?(0, LATE_SUBMISSION_MAX_DAY)
      raise ArgumentError, "O prazo precisa ser um dia entre 0 e #{LATE_SUBMISSION_MAX_DAY}"
    end
    find_or_initialize_by(key: "late_submission_day").update!(value: day.to_s)
  end
end
