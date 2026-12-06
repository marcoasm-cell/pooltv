class AddFramePointsToMatches < ActiveRecord::Migration[8.1]
  def change
    # Snooker ("frames" scoring): points of the frame in play, the score
    # being the frames won
    add_column :matches, :home_frame_points, :integer, null: false, default: 0
    add_column :matches, :away_frame_points, :integer, null: false, default: 0
    # frame: the event changed the frame points, not the score. Winning a
    # frame resets them, so its event keeps them to give them back on undo
    add_column :match_events, :frame, :boolean, null: false, default: false
    add_column :match_events, :home_frame_points_before, :integer
    add_column :match_events, :away_frame_points_before, :integer

    # Databases already seeded get the new built-in game type
    reversible do |dir|
      dir.up do
        execute <<~SQL
          INSERT INTO game_types (account_id, key, name, scoring_mode, default_target, break_rule, created_at, updated_at)
          SELECT NULL, 'snooker', 'Snooker', 'frames', 3, 'alternate', NOW(), NOW()
          WHERE NOT EXISTS (SELECT 1 FROM game_types WHERE account_id IS NULL AND key = 'snooker')
        SQL
      end
      dir.down do
        execute "DELETE FROM game_types WHERE account_id IS NULL AND key = 'snooker' AND id NOT IN (SELECT game_type_id FROM matches UNION SELECT game_type_id FROM tournaments)"
      end
    end
  end
end
