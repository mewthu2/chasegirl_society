# Configurações gerais (Admin): prazo para enviar entregas do mês anterior.
class SettingsController < ApplicationController
  before_action :require_admin

  def edit
    @late_submission_day = Setting.late_submission_day
  end

  def update
    Setting.late_submission_day = params[:late_submission_day]
    redirect_to edit_settings_path, notice: "Prazo atualizado."
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    @late_submission_day = params[:late_submission_day]
    flash.now[:alert] = e.message
    render :edit, status: :unprocessable_entity
  end
end
