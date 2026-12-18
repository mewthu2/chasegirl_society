class DashboardController < ApplicationController
  def show
    return redirect_to portal_path unless staff?

    @influencers = Influencer.active.ordered.select { _1.active_in?(selected_month) }
    load_delivery_ratings
    @statements = @influencers.map { _1.statement_for(selected_month) }
    @pending_proofs = Proof.pending.includes(:influencer, images_attachments: :blob).recent.limit(8)
    @pending_count = Proof.pending.count

    @goal_met = @statements.count(&:goal_met?)
    @amount_due = @statements.sum(&:amount_due)
    payable = MonthlyStatement.payable.for_month(selected_month)
    @payable_total = payable.sum(:amount_payable)
    @payable_count = payable.count

    @contracted = @statements.sum(&:amount_contracted)

    @channel_totals = Influencer::CHANNELS.index_with do |kind|
      list = @influencers.select { _1.goal_for(kind).positive? }
      goal = list.sum { _1.goal_for(kind) }
      done = @statements.sum { [_1.delivered_for(kind), _1.influencer.goal_for(kind)].min }
      { goal:, done: }
    end
  end

  def ranking
    return redirect_to portal_path unless staff?
    @ranking_end = Date.current.beginning_of_month
    @ranking_start = @ranking_end - 11.months
    @influencers = Influencer.active.ordered.select { _1.active_in?(@ranking_end) }
    approved = Proof.approved.where(influencer_id: @influencers.map(&:id), month: @ranking_start..@ranking_end)
    delivered = approved.group(:influencer_id, :month, :kind).sum(:quantity)
    rated = approved.where.not(delivery_rating: nil)
    @delivery_rating_averages = rated.group(:influencer_id).average(:delivery_rating)
    @delivery_rating_counts = rated.group(:influencer_id).count
    months = (0..11).map { |n| @ranking_start.advance(months: n) }
    @ranking = @influencers.map do |i|
      completed = months.count do |month|
        i.active_in?(month) && i.channels.any? && i.channels.all? { |kind| delivered.fetch([i.id, month, kind], 0) >= i.goal_for(kind) }
      end
      { influencer: i, completed: completed }
    end.sort_by { |row| [-row[:completed], row[:influencer].name.downcase] }
  end

  private

  def load_delivery_ratings
    rated = Proof.approved.for_month(selected_month).where(influencer_id: @influencers.map(&:id)).where.not(delivery_rating: nil)
    @delivery_rating_averages = rated.group(:influencer_id).average(:delivery_rating)
    @delivery_rating_counts = rated.group(:influencer_id).count
    @delivery_rating_average = rated.average(:delivery_rating)
    @delivery_rating_count = @delivery_rating_counts.values.sum
  end
end
