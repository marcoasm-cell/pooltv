import { roundLabel } from '../format.ts';
import { t } from '../i18n/index.svelte.ts';
import type { Match, OverlayConfig, PoolTable } from '../types.ts';

/** Ticks every second so time-based overlay states (winner banner) expire */
export function useClock() {
	let now = $state(Date.now());
	$effect(() => {
		const id = setInterval(() => (now = Date.now()), 1000);
		return () => clearInterval(id);
	});
	return {
		get now() {
			return now;
		}
	};
}

export type TableView = 'live' | 'winner' | 'waiting' | 'hidden';

/** What a table overlay shows right now */
export function tableView(table: PoolTable | null, config: OverlayConfig, now: number): TableView {
	if (!table || table.overlay.visible === false || table.overlay.visible === 'false') return 'hidden';
	const m = table.current_match;
	if (m?.status === 'live') return 'live';
	if (m?.status === 'finished' && m.finished_at) {
		const shownUntil = Date.parse(m.finished_at) + config.winner_banner_seconds * 1000;
		if (now < shownUntil) return 'winner';
	}
	return config.idle_mode === 'waiting' ? 'waiting' : 'hidden';
}

/**
 * A game of a team match played as a single rack: its own score says nothing (0–0, then 1–0),
 * so the team score takes its place and the players only show who is on and who won.
 */
export function singleRack(m: Match) {
	return !!m.team_match && m.target === 1 && m.game_type.scoring_mode !== 'points';
}

/** "Game 9" of a team match */
export function gameLabel(m: Match) {
	return m.rubber_number ? t('score.game', { n: m.rubber_number }) : t('common.singleGame');
}

export function raceLabel(m: Match) {
	if (singleRack(m)) return t('common.singleGame');
	return m.game_type.scoring_mode === 'points' ? t('common.toPoints', { n: m.target }) : t('common.raceTo', { n: m.target });
}

/**
 * Caption of a match on the overlays: its name (or its tournament's), the round and the rubber.
 * A standalone team match is stored as a "friendly" tournament; that round name means nothing on air.
 * `withGame` off: without the rubber, where the scoreboard already says which game it is.
 */
export function matchCaption(m: Match, tableName?: string, withGame = true) {
	return [
		m.name ?? m.tournament?.name,
		m.round_label?.key === 'friendly' ? null : roundLabel(m.round_label),
		withGame && m.team_match && m.rubber_number ? t('overlay.rubber', { n: m.rubber_number }) : null,
		tableName
	]
		.filter(Boolean)
		.join(' · ');
}

/** What the team score counts towards, e.g. "race to 9" */
export function teamTargetLabel(tm: NonNullable<Match['team_match']>) {
	if (tm.win_condition === 'racks') return t('overlay.racks');
	return tm.target ? t('common.raceToLower', { n: tm.target }) : t('overlay.rubbers');
}

/** Team match set not to show who plays: overlays show the team names instead of the players */
export function playersHidden(m: Match) {
	return !!m.team_match && !m.team_match.show_player_names;
}

/** The name the overlays show for a side: the players, or their team when the names are hidden */
export function sideName(m: Match, side: 'home' | 'away') {
	return (playersHidden(m) && m.team_match![side].name) || m[side].name;
}

/** "Up next: …" of a table, with the team names when the players are hidden */
export function upNextLabel(next: NonNullable<PoolTable['next_match']>) {
	const teams = next.players_hidden ? next.team_names : undefined;
	return t('common.upNextMatch', { home: teams?.home ?? next.home.name, away: teams?.away ?? next.away.name });
}

export function winnerName(m: Match) {
	return m.winner_side ? sideName(m, m.winner_side) : '';
}
