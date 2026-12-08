# A live stream on air on the club's YouTube channel. Rows come and go with
# Youtube::LiveChecker: one that is no longer live is deleted.
#
# The table a stream belongs to, in order:
#   1. the one picked by hand (pool_table_id)
#   2. the table whose name is in the stream's title ("Mesa 1", not "Mesa 10")
#   3. when one stream is left that names no table, every table without its own
#      (one camera for the whole room)
class LiveStream < ApplicationRecord
  belongs_to :account
  belongs_to :pool_table, optional: true

  validates :video_id, presence: true

  # The stream of a table, or nil
  def self.for_table(table)
    lives = table.account.live_streams.order(:started_at, :id).to_a
    return if lives.empty?

    lives.find { _1.pool_table_id == table.id } ||
      lives.find { !_1.pool_table_id && _1.mentions?(table.name) } ||
      begin
        names = table.account.pool_tables.map(&:name)
        free = lives.reject { |l| l.pool_table_id || names.any? { l.mentions?(_1) } }
        free.first if free.one?
      end
  end

  # Is the table's name in the title, as a whole word? Case and accents aside
  def mentions?(name)
    needle = self.class.normalize(name)
    return false if needle.empty?

    self.class.normalize(title).match?(/(?<![[:alnum:]])#{Regexp.escape(needle)}(?![[:alnum:]])/)
  end

  def self.normalize(text)
    I18n.transliterate(text.to_s).downcase.squish
  end

  def as_json_for_table
    { video_id:, title: }
  end
end
