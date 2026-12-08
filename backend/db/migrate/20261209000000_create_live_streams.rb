class CreateLiveStreams < ActiveRecord::Migration[8.1]
  def change
    # The club's YouTube channel, where its live streams are looked for
    add_column :accounts, :youtube_channel_id, :string
    add_column :accounts, :youtube_channel_name, :string
    add_column :accounts, :youtube_checked_at, :datetime

    # Live streams on air right now on the club's channel (see Youtube::LiveChecker)
    create_table :live_streams do |t|
      t.references :account, null: false, foreign_key: true
      # Picked by hand; otherwise the table is found by the stream's title
      t.references :pool_table, foreign_key: { on_delete: :nullify }
      t.string :video_id, null: false
      t.string :title
      t.datetime :started_at
      t.timestamps
    end
    add_index :live_streams, %i[account_id video_id], unique: true
  end
end
