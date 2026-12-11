export type Side = 'home' | 'away';

/** A round of a tournament, named by the client in its language */
export interface RoundName {
	key: 'final' | 'semi_final' | 'quarter_final' | 'round' | 'winners_final' | 'losers_round' | 'grand_final' | 'grand_final_reset' | 'friendly';
	round: number;
}

export interface Player {
	id: number;
	name: string;
	nickname: string | null;
	display_name: string;
	country_code: string | null;
	/** Favourites come first in every list (the API already sorts them) */
	favorite: boolean;
	fpb_license: number | null;
	fpb_club: string | null;
	/** Path on the API of a square photo; use with photoUrl() */
	photo_url: string | null;
}

export interface Team {
	id: number;
	name: string;
	display_name: string;
	fpb_code: string | null;
	fpb_club: string | null;
	roster?: (Player & { captain: boolean })[];
}

/** Federação Portuguesa de Bilhar data, read live from portalbilhar.pt */
export interface FpbTeam {
	code: string;
	name: string;
	club: string | null;
	status: string | null;
	district: string | null;
	team_id: number | null;
}

export interface FpbAthlete {
	license: number;
	name: string;
	full_name: string | null;
	club: string | null;
	district: string | null;
	player_id: number | null;
}

export interface FpbImportResult {
	players_created: number;
	players_updated: number;
	teams_created: number;
	teams_updated: number;
	roster_added: number;
	photos_queued: number;
}

export type ScoringMode = 'racks' | 'points' | 'frames';

export interface GameType {
	id: number;
	key: string;
	name: string;
	/** frames (snooker): like racks, plus the points of the frame in play */
	scoring_mode: ScoringMode;
	default_target: number;
	break_rule: 'alternate' | 'winner' | 'loser';
	rules_url: string | null;
	built_in: boolean;
}

export interface MatchSide {
	name: string;
	score: number;
	/** Snooker: points of the frame in play (0 in other games) */
	frame_points: number;
	players: Player[];
}

export interface TeamSide {
	name: string | null;
	score: number;
}

export interface Match {
	id: number;
	/** Key of the public page (/m/<token>) */
	public_token: string;
	/** Optional name given when creating a match outside any tournament */
	name: string | null;
	status: 'scheduled' | 'live' | 'finished';
	kind: 'singles' | 'doubles';
	target: number;
	rubber_number: number | null;
	breaking_side: Side | null;
	winner_side: Side | null;
	started_at: string | null;
	finished_at: string | null;
	pool_table_id: number | null;
	queue_position: number | null;
	game_type: { key: string; name: string; scoring_mode: ScoringMode };
	/** Snooker: reds racked per frame (15, 10 or 6) */
	reds: number;
	/** Snooker: points left on the table in the frame in play (null when not live or not snooker) */
	points_remaining: number | null;
	home: MatchSide;
	away: MatchSide;
	fixture_id: number | null;
	tournament: { id: number; name: string; kind: string; format: string; public_token?: string } | null;
	round_label: RoundName | null;
	team_match: {
		win_condition: 'rubbers' | 'racks';
		target: number | null;
		rubbers: number;
		/** Off: overlays show only the teams and the team score, not who plays nor the game score */
		show_player_names: boolean;
		home: TeamSide;
		away: TeamSide;
	} | null;
	/** Plays cut from the table's YouTube live (not in the short form of a match, e.g. inside a fixture) */
	clips?: MatchClip[];
}

/** A play of a match: a stretch of a YouTube video (no video is kept) */
export interface MatchClip {
	id: number;
	title: string | null;
	youtube_video_id: string;
	start_seconds: number;
	end_seconds: number;
	/** auto: cut when a rack was won (Settings → auto clips) */
	source: 'manual' | 'auto';
	created_at: string;
}

/** A play on a tournament's public page, with the match it is from */
export interface TournamentClip extends MatchClip {
	match: { id: number; public_token: string; home: string; away: string };
}

/** A YouTube live of the club; one live may show several tables */
export interface LiveStream {
	id: number;
	name: string;
	youtube_video_id: string;
	url: string;
	/** When it really started on YouTube: clips are worked out from it */
	started_at: string | null;
	/** Seconds the live runs behind the room */
	delay_seconds: number;
	ended_at: string | null;
	/** Started and not ended: clips can be cut */
	ready: boolean;
	pool_table_ids: number[];
	/** Only in the answer to refresh: false when YouTube did not answer (no API key, or it failed) */
	youtube_answered?: boolean;
}

/** What is sent to create or change a live */
export interface LiveStreamInput {
	name?: string;
	url: string;
	started_at?: string | null;
	delay_seconds?: number;
	ended_at?: string | null;
	pool_table_ids: number[];
}

export interface OverlayConfig {
	idle_mode: 'hidden' | 'waiting';
	winner_banner_seconds: number;
	all_tables_layout: 'split' | 'grid' | 'sidebar' | 'ticker';
	show_pool_tv_logo: boolean;
	sponsor_seconds: number;
	/** QR code to the public page of the match or tournament */
	show_qr: boolean;
	/** The club's theme colour, "#rrggbb": the accent of the overlays */
	theme_color: string;
	/** A play saved on each rack won, from the table's YouTube live (club setting) */
	auto_clips?: boolean;
	visible?: boolean | string;
}

export interface Sponsor {
	id: number;
	name: string;
	logo_url: string | null;
	/** Shown on the sponsor's card on the overlays */
	email?: string | null;
	/** Only for admins (the overlays only get the active ones) */
	active?: boolean;
	position?: number;
}

/** What the overlays show around the scores: the club and its sponsors */
export interface Branding {
	name: string;
	logo_url: string | null;
	/** Accent colour of the overlays, "#rrggbb" */
	theme_color?: string;
	sponsors: Sponsor[];
}

/** Shot clock of a table, shared by every device and overlay (remaining_ms: when it was sent) */
export interface ShotClockState {
	on: boolean;
	seconds: number;
	running: boolean;
	remaining_ms: number;
	full_ms: number;
	used_ext: Side[];
}

export interface PoolTable {
	id: number;
	name: string;
	position: number;
	active: boolean;
	overlay: OverlayConfig;
	shot_clock: ShotClockState;
	/** The YouTube live the table is on (signed-in only); ready: clips can be saved */
	live_stream?: { id: number; name: string; ready: boolean; youtube_video_id: string } | null;
	overlay_token?: string;
	/** Key of the table's public referee page (scoring screen only) */
	referee_token?: string;
	/** Managers only: the cloth's corners for the ball tracker, if marked */
	calibration?: TableCalibration | null;
	current_match: Match | null;
	/** players_hidden: a team match rubber whose player names stay off the overlays; team_names then come along */
	next_match: (Match & { players_hidden?: boolean; team_names?: { home: string | null; away: string | null } }) | null;
	queue?: Match[];
}

export interface Entry {
	id: number;
	seed: number | null;
	/** First-round position chosen before the start (1 = home of game 1) */
	draw_position: number | null;
	name: string;
	display_name: string;
	player: Player | null;
	team: Team | null;
	/** Standalone team match: positions and bench for substitutions */
	lineup: {
		slots: { starter: Player; current: Player }[];
		bench: (Player & { starter_slot: number | null; reserve: boolean })[];
	} | null;
}

export interface Fixture {
	id: number;
	tournament_id: number;
	bracket: 'winners' | 'losers' | 'grand_final' | 'group';
	round: number;
	position: number;
	status: 'pending' | 'ready' | 'live' | 'finished' | 'void';
	home_score: number;
	away_score: number;
	home_bye: boolean;
	away_bye: boolean;
	round_label: RoundName;
	home: Entry | null;
	away: Entry | null;
	winner_entry_id: number | null;
	/** Where the winner and the loser go next (elimination brackets) */
	winner_to_id?: number | null;
	winner_to_slot?: 'home' | 'away' | null;
	loser_to_id?: number | null;
	loser_to_slot?: 'home' | 'away' | null;
	matches?: Match[];
}

export interface StandingRow {
	entry: Entry;
	played: number;
	won: number;
	drawn: number;
	lost: number;
	score_for: number;
	score_against: number;
	points: number;
}

export interface Tournament {
	id: number;
	name: string;
	kind: 'individual' | 'team';
	format: 'single_elimination' | 'double_elimination' | 'round_robin' | 'friendly';
	target: number;
	status: 'draft' | 'running' | 'finished';
	starts_on: string | null;
	grand_final_reset: boolean;
	team_match_format: ('singles' | 'doubles')[];
	team_win_condition: 'rubbers' | 'racks';
	team_target: number | null;
	/** Team tournaments: whether the overlays show the player names and game scores */
	show_player_names: boolean;
	ended_early: boolean;
	/** Tables the matches are dealt to automatically, in the order picked */
	pool_table_ids: number[];
	/** Key of the public page (/t/<token>) */
	public_token: string;
	/** Set when archived: out of the list of tournaments */
	archived_at: string | null;
	game_type: GameType;
	entries_count: number;
	entries?: Entry[];
	fixtures?: Fixture[];
	winner?: Entry | null;
	standings?: StandingRow[];
}

export interface User {
	id: number;
	name: string;
	email: string;
	role: 'owner' | 'scorer';
	/** Platform admin: manages every account */
	admin: boolean;
	/** The user's own account (a platform admin may be looking at another one) */
	account_id: number;
}

/** An account as platform admins see it in the list of accounts */
export interface AdminAccount {
	id: number;
	name: string;
	users_count: number;
	owners: { id: number; name: string; email: string }[];
	created_at: string;
}

export interface Account {
	id: number;
	name: string;
	logo_url?: string | null;
	/** The club's theme colour, "#rrggbb" (in the session's account): accent of the app and overlays */
	theme_color?: string;
	overlay_settings?: OverlayConfig;
	overlay_token?: string | null;
}

/** What a public page knows of the club's tables: their names, and the YouTube live on air */
export interface PublicTable {
	id: number;
	name: string;
	stream?: { video_id: string; title: string | null } | null;
}

/** The 4 corners of a table's cloth in the video, as fractions of the frame (0..1);
 * video_id/at: the frame they were marked on */
export interface TableCalibration {
	corners: [number, number][];
	table_cm?: [number, number];
	video_id?: string;
	at?: number | null;
}

/** A ball's path in a shot: points are [video second, x cm, y cm] on the table as the
 * camera sees it; gaps: stretches it was hidden (by a player); cue: the first to move;
 * potted: it went in (its last point is the pocket) */
export interface ShotBall {
	id: number;
	cls: string;
	cue: boolean;
	potted?: boolean;
	/** Its colour as filmed (#rrggbb), and whether it looks striped (older analyses lack them) */
	rgb?: string;
	striped?: boolean;
	points: [number, number, number][];
	gaps: [number, number][];
	/** Stretches it was not seen because a player (hand, arm, head) was over it (older analyses lack them) */
	covered?: [number, number][];
	/** A break: from the contact until the balls spread out, the tracker cannot tell them apart; no path there */
	blind?: [number, number];
	/** A break: the cue ball on its way to the rack (after the contact its track went on as another ball) */
	approach?: boolean;
	/** Seen last before the shot ended, not into a pocket: the tracker lost it (it goes on as another ball) */
	lost?: boolean;
}

export type ShotCover = [number, [number, number][][]];

/** A shot the tracker saw on a table's video (seconds of the YouTube video) */
export interface MatchShot {
	id: number;
	pool_table_id: number;
	match_id: number | null;
	live_stream_id: number | null;
	youtube_video_id: string;
	start_seconds: number;
	end_seconds: number;
	source: 'live' | 'lab';
	scan_id: string | null;
	moving_balls: number;
	status: 'detected' | 'analysing' | 'ready' | 'failed' | 'empty';
	error: string | null;
	hidden: boolean;
	hidden_reason: string | null;
	trajectory?: {
		balls: ShotBall[];
		/** What covered a ball (a player's arm, head), as it falls on the cloth, every ~0.2 s
		 * while it did: [video second, polygons [[x cm, y cm], ...]] (older analyses lack them) */
		covers?: ShotCover[];
		table_cm: [number, number];
		fps: number;
		cpu_s?: number;
		wall_s?: number;
	} | null;
}

/** How far a scan of the shot finder has got (cable "tracker_scan") */
export interface TrackerScan {
	scan_id: string;
	status: 'queued' | 'running' | 'done' | 'failed';
	done: number;
	total: number;
	shots?: number;
	error?: string | null;
}
