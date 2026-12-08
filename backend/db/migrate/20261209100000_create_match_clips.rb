class CreateMatchClips < ActiveRecord::Migration[8.1]
  def up
    # The live streams found on the club's channel give way to lives the club
    # registers by hand, each one shown on any of its tables
    drop_table :live_streams
    remove_column :accounts, :youtube_channel_id
    remove_column :accounts, :youtube_channel_name
    remove_column :accounts, :youtube_checked_at

    # A YouTube live: one camera may show several tables
    create_table :live_streams do |t|
      t.references :account, null: false, foreign_key: true
      t.string :name, null: false
      t.string :youtube_video_id, null: false
      # When the live really started on YouTube; the clips are worked out from it
      t.datetime :started_at
      # The live is this many seconds behind the room
      t.integer :delay_seconds, default: 0, null: false
      t.datetime :ended_at
      t.timestamps
    end

    # Each table is on one live at most
    add_reference :pool_tables, :live_stream, foreign_key: { on_delete: :nullify }

    # A play of a match: a stretch of a YouTube video (nothing is downloaded)
    create_table :match_clips do |t|
      t.references :match, null: false, foreign_key: true
      t.references :live_stream, foreign_key: { on_delete: :nullify }
      t.references :match_event, foreign_key: { on_delete: :nullify }
      t.references :user, foreign_key: { on_delete: :nullify }
      # Copied from the live, so the clip outlives it
      t.string :youtube_video_id, null: false
      t.integer :start_seconds, null: false
      t.integer :end_seconds, null: false
      t.string :title
      t.string :source, null: false, default: "manual"
      t.timestamps
    end
  end

  def down
    drop_table :match_clips
    remove_reference :pool_tables, :live_stream, foreign_key: true
    drop_table :live_streams

    add_column :accounts, :youtube_channel_id, :string
    add_column :accounts, :youtube_channel_name, :string
    add_column :accounts, :youtube_checked_at, :datetime
    create_table :live_streams do |t|
      t.references :account, null: false, foreign_key: true
      t.references :pool_table, foreign_key: { on_delete: :nullify }
      t.string :video_id, null: false
      t.string :title
      t.datetime :started_at
      t.timestamps
    end
    add_index :live_streams, %i[account_id video_id], unique: true
  end
end
