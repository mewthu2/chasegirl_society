class AddDeliveryRatingToProofs < ActiveRecord::Migration[8.1]
  def change
    add_column :proofs, :delivery_rating, :integer
  end
end

