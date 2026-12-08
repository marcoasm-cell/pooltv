class Api::AccountsController < ApplicationController
  before_action :require_manager!, except: :show

  def show
    render json: account_json
  end

  def update
    attrs = params.permit(:name)
    if params[:overlay_settings].is_a?(ActionController::Parameters)
      settings = params[:overlay_settings].permit(*Account::OVERLAY_DEFAULTS.keys).to_h
      attrs[:overlay_settings] = current_account.overlay_settings.merge(settings)
    end
    current_account.assign_attributes(attrs)
    set_youtube_channel(params[:youtube_channel]) if params.key?(:youtube_channel)
    current_account.save!
    check_youtube_now if @check_youtube
    current_account.pool_tables.each(&:broadcast)
    # The all-tables overlay reloads its settings on a branding message
    Broadcaster.branding(current_account)
    render json: account_json
  end

  # The club's logo for the overlays: multipart upload, field "logo"
  def logo
    current_account.attach_logo!(params.require(:logo))
    Broadcaster.branding(current_account)
    render json: account_json
  end

  def remove_logo
    current_account.logo.purge_later
    Broadcaster.branding(current_account.reload)
    render json: account_json
  end

  def regenerate_overlay_token
    current_account.regenerate_overlay_token
    render json: account_json
  end

  private

  def account_json
    a = current_account
    { id: a.id, name: a.name, logo_url: a.logo_path, overlay_settings: a.overlay_config, overlay_token: (a.overlay_token if current_user.manager?),
      youtube: { channel_id: a.youtube_channel_id, channel_name: a.youtube_channel_name, checked_at: a.youtube_checked_at, configured: Youtube::Client.configured? } }
  end

  # A failure here is not the club's: the job tries again within a minute
  def check_youtube_now
    Youtube::LiveChecker.new(current_account).check!
  rescue Errors::YoutubeUnavailable => e
    Rails.logger.warn("[accounts#update] YouTube check failed: #{e.message}")
  end

  # The club's YouTube channel, from a link, an @handle or an id; blank removes it.
  # Live streams are looked for at once, so the club sees them without waiting.
  def set_youtube_channel(input)
    if input.blank?
      current_account.assign_attributes(youtube_channel_id: nil, youtube_channel_name: nil, youtube_checked_at: nil)
      current_account.live_streams.delete_all
      return
    end

    channel = Youtube::Client.new.channel(input)
    raise Errors::InvalidState, I18n.t("app_errors.youtube_channel_not_found") unless channel
    return if channel[:id] == current_account.youtube_channel_id

    current_account.live_streams.delete_all
    current_account.assign_attributes(youtube_channel_id: channel[:id], youtube_channel_name: channel[:name], youtube_checked_at: nil)
    @check_youtube = true
  end
end
