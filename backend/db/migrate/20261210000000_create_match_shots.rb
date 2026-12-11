class CreateMatchShots < ActiveRecord::Migration[8.1]
  def change
    # Where the table is in its live's picture: the 4 corners of the cloth, as fractions
    # of the frame ({ corners: [[x, y] x 4], table_cm: [length, width] }); nil = not set up
    add_column :pool_tables, :calibration, :jsonb

    # A shot seen by the tracker on a table's video: when it happened (seconds of the
    # YouTube video, like clips) and, once analysed, the balls' paths
    create_table :match_shots do |t|
      t.references :account, null: false, foreign_key: true
      t.references :pool_table, null: false, foreign_key: { on_delete: :cascade }
      t.references :match, foreign_key: { on_delete: :nullify }
      t.references :live_stream, foreign_key: { on_delete: :nullify }
      t.string :youtube_video_id, null: false
      t.float :start_seconds, null: false
      t.float :end_seconds, null: false
      # Wall-clock time the tracker saw it (lives only)
      t.datetime :seen_at
      # live: found while watching a live; lab: found by the shot finder on a recorded video
      t.string :source, null: false, default: "live"
      t.string :scan_id
      # Balls that moved (light mode count; a break moves many)
      t.integer :moving_balls, null: false, default: 0
      # detected -> analysing -> ready | failed | empty (the analysis found no shot)
      t.string :status, null: false, default: "detected"
      t.jsonb :trajectory
      t.string :error
      # Kept but not shown: e.g. balls being collected and racked between games
      t.boolean :hidden, null: false, default: false
      t.string :hidden_reason
      t.timestamps
    end
    add_index :match_shots, %i[pool_table_id youtube_video_id start_seconds]
  end
end
