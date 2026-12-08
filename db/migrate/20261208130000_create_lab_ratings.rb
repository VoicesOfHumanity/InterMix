# Lab picks are translated into ordinary forum ratings (see app/lib/lab/ratings.rb).
# This remembers which ratings the lab wrote and with what values, so the lab only
# ever updates its own: once the person rates the post themselves in the forum
# (the values no longer match), the row is marked released and the lab lets go.
class CreateLabRatings < ActiveRecord::Migration[8.0]
  def change
    create_table :lab_ratings, options: 'ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci' do |t|
      t.integer :participant_id, null: false
      t.integer :lab_answer_id, null: false
      t.integer :rating_id, null: false
      t.integer :approval, null: false
      t.integer :interest, null: false
      t.boolean :released, null: false, default: false
      t.timestamps
    end
    add_index :lab_ratings, [:participant_id, :lab_answer_id], unique: true
    add_index :lab_ratings, :rating_id
  end
end
