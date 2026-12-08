# A forum rating the lab wrote from someone's picks. See app/lib/lab/ratings.rb
class LabRating < ApplicationRecord
  belongs_to :lab_answer
  belongs_to :rating
end
