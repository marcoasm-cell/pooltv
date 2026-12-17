<!--
  Lower-third scoreboard of one table: team bar, players, score, break.
  Team match of single racks: the team score is the main one, with the players in a line under it.
-->
<script lang="ts">
	import { fly, fade } from 'svelte/transition';
	import { t } from '../i18n/index.svelte.ts';
	import type { Match, ShotClockState, Side } from '../types.ts';
	import { useShotClock } from '../shotClock.svelte.ts';
	import { gameLabel, matchCaption, playersHidden, raceLabel, sideName, singleRack, teamTargetLabel, winnerName } from './state.svelte.ts';

	let {
		match,
		view,
		tableName,
		showMeta = true,
		showTeams = true,
		shotClock = null
	}: {
		match: Match;
		view: 'live' | 'winner';
		tableName: string;
		showMeta?: boolean;
		/** Off when the team score is already shown elsewhere (split overlay header) */
		showTeams?: boolean;
		/** The table's shot clock: shown under the score while it is on and the match is live */
		shotClock?: ShotClockState | null;
	} = $props();

	const clock = useShotClock(() => shotClock);
	const showClock = $derived(view === 'live' && match.status === 'live' && !!shotClock?.on);

	const tm = $derived(match.team_match);
	const single = $derived(singleRack(match));
	const teamMain = $derived(single && showTeams);
	const meta = $derived(matchCaption(match, tableName, !single));
	// Snooker: the points of the frame in play, while it is played
	const framePoints = $derived(match.game_type.scoring_mode === 'frames' && match.status === 'live');
</script>

{#snippet breakDot(side: Side)}
	{#if match.status === 'live'}<span class="break" class:on={match.breaking_side === side}></span>{/if}
{/snippet}

{#snippet points(side: Side)}
	{#if framePoints}<span class="frame-pts">{match[side].frame_points}</span>{/if}
{/snippet}

<div class="board" in:fly={{ y: 60, duration: 450 }} out:fade={{ duration: 300 }}>
	{#if view === 'winner'}
		<div class="banner" in:fly={{ y: 20, duration: 400 }}>{t('overlay.winner', { name: winnerName(match) })}</div>
	{/if}

	{#if tm && showTeams && !single}
		<div class="teams">
			<span class="team" style:--team="#1e5aa8">{tm.home.name}</span>
			<span class="team-score">{tm.home.score}</span>
			<span class="team-sep">{teamTargetLabel(tm)}</span>
			<span class="team-score">{tm.away.score}</span>
			<span class="team" style:--team="#b0302a">{tm.away.name}</span>
		</div>
	{/if}

	{#if tm && teamMain}
		<!-- Single racks: the score that counts is the teams', the players go under it -->
		<div class="main">
			<div class="name home"><span class="txt">{tm.home.name}</span></div>
			{#key tm.home.score}<div class="score" in:fly={{ y: -18, duration: 250 }}>{tm.home.score}</div>{/key}
			<div class="race">
				<span>{teamTargetLabel(tm)}</span>
				<small>{match.game_type.name}</small>
			</div>
			{#key tm.away.score}<div class="score" in:fly={{ y: -18, duration: 250 }}>{tm.away.score}</div>{/key}
			<div class="name away"><span class="txt">{tm.away.name}</span></div>
		</div>
		<div class="players">
			<div class="player home" class:winner={match.winner_side === 'home'}>
				{@render breakDot('home')}
				{#if !playersHidden(match)}<span class="txt">{match.home.name}</span>{/if}
				{@render points('home')}
			</div>
			<span class="game">{gameLabel(match)}</span>
			<div class="player away" class:winner={match.winner_side === 'away'}>
				{@render points('away')}
				{#if !playersHidden(match)}<span class="txt">{match.away.name}</span>{/if}
				{@render breakDot('away')}
			</div>
		</div>
	{:else}
		<div class="main" class:no-score={single}>
			<div class="name home" class:winner={match.winner_side === 'home'}>
				{@render breakDot('home')}
				<span class="txt">{sideName(match, 'home')}</span>
				{@render points('home')}
			</div>
			{#if !single}{#key match.home.score}<div class="score" in:fly={{ y: -18, duration: 250 }}>{match.home.score}</div>{/key}{/if}
			<div class="race">
				<span>{single ? gameLabel(match) : raceLabel(match)}</span>
				<small>{match.game_type.name}</small>
			</div>
			{#if !single}{#key match.away.score}<div class="score" in:fly={{ y: -18, duration: 250 }}>{match.away.score}</div>{/key}{/if}
			<div class="name away" class:winner={match.winner_side === 'away'}>
				{@render points('away')}
				<span class="txt">{sideName(match, 'away')}</span>
				{@render breakDot('away')}
			</div>
		</div>
	{/if}

	{#if showClock}
		<div class="shot-clock" class:warn={!clock.expired && clock.remaining <= 10} class:expired={clock.expired}
			in:fly={{ y: -10, duration: 250 }} out:fade={{ duration: 200 }}>
			<span class="sc-time">{clock.expired ? t('score.shotClockTime') : clock.remaining}</span>
			<span class="sc-bar" style:transform="scaleX({clock.progress})"></span>
		</div>
	{/if}

	{#if view !== 'winner' && meta && showMeta}
		<div class="meta">{meta}</div>
	{/if}
</div>

<style>
	.board {
		display: flex;
		flex-direction: column;
		align-items: center;
		font-family: 'Inter', 'Segoe UI', system-ui, sans-serif;
		color: #fff;
		/* 1170px on a full 1920 canvas, shrinks to the space it is given (e.g. 960x1080 side by side) */
		width: min(1170px, 100%);
		/* The sizes below follow the room the board gets, not the canvas */
		container-type: inline-size;
		filter: drop-shadow(0 8px 24px rgb(0 0 0 / 0.45));
	}
	/* Shot clock: a small tab under the score */
	.shot-clock {
		position: relative;
		min-width: 110px;
		padding: 4px 18px 7px;
		border-radius: 0 0 10px 10px;
		background: rgb(8 8 8 / 0.94);
		box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08);
		overflow: hidden;
		text-align: center;
	}
	.sc-time {
		font-family: 'Manrope', 'Inter', sans-serif;
		font-size: 26px;
		font-weight: 800;
		font-variant-numeric: tabular-nums;
	}
	.sc-bar {
		position: absolute;
		left: 0;
		right: 0;
		bottom: 0;
		height: 3px;
		transform-origin: left;
		background: var(--accent, #f8c045);
		transition: transform 0.1s linear;
	}
	.shot-clock.warn .sc-time {
		color: #fbbf24;
	}
	.shot-clock.warn .sc-bar {
		background: #fbbf24;
	}
	.shot-clock.expired .sc-time {
		color: #fca5a5;
	}
	.shot-clock.expired {
		box-shadow: inset 0 0 0 1.5px #ef4444;
	}
	.teams {
		display: flex;
		align-items: stretch;
		background: rgb(8 8 8 / 0.94);
		border-radius: 10px 10px 0 0;
		overflow: hidden;
		max-width: 100%;
		font-weight: 700;
		font-size: 22px;
	}
	.team {
		padding: 6px 18px;
		background: var(--team);
		text-transform: uppercase;
		letter-spacing: 0.04em;
		min-width: 150px;
		text-align: center;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.team-score {
		padding: 6px 16px;
		font-variant-numeric: tabular-nums;
	}
	.team-sep {
		align-self: center;
		white-space: nowrap;
		font-size: 13px;
		font-weight: 500;
		opacity: 0.6;
		text-transform: uppercase;
	}
	.main {
		display: grid;
		width: 100%;
		box-sizing: border-box;
		grid-template-columns: minmax(0, 1fr) 90px 150px 90px minmax(0, 1fr);
		align-items: stretch;
		height: 76px;
		border-radius: 14px;
		overflow: hidden;
		box-shadow:
			inset 0 0 0 1px rgb(255 255 255 / 0.08),
			inset 0 2px 0 var(--accent, #f8c045);
		background: rgb(8 8 8 / 0.94);
	}
	/* Single racks with the team score shown elsewhere: just who plays */
	.main.no-score {
		grid-template-columns: minmax(0, 1fr) 150px minmax(0, 1fr);
	}
	/* Who is playing, under the team score */
	.players {
		display: grid;
		grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr);
		align-items: center;
		gap: 18px;
		box-sizing: border-box;
		max-width: calc(100% - 40px);
		padding: 7px 22px;
		border-radius: 0 0 12px 12px;
		background: rgb(8 8 8 / 0.88);
		font-size: 22px;
		font-weight: 600;
	}
	.player {
		min-width: 0;
		display: flex;
		align-items: center;
		gap: 10px;
		white-space: nowrap;
	}
	.player.home {
		justify-content: flex-end;
	}
	.player.winner {
		color: var(--accent, #f8c045);
	}
	.game {
		font-size: 15px;
		font-weight: 500;
		opacity: 0.65;
		text-transform: uppercase;
		letter-spacing: 0.06em;
		white-space: nowrap;
	}
	.name {
		min-width: 0;
		display: flex;
		align-items: center;
		gap: 14px;
		padding: 0 24px;
		font-size: 30px;
		font-weight: 700;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	/* Long names end in an ellipsis instead of overflowing the panel */
	.txt {
		min-width: 0;
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.name.home {
		justify-content: flex-end;
		background: linear-gradient(90deg, transparent, rgb(30 90 168 / 0.4));
	}
	.name.away {
		background: linear-gradient(270deg, transparent, rgb(176 48 42 / 0.4));
	}
	.name.winner {
		color: var(--accent, #f8c045);
	}
	/* Snooker: points of the frame in play, by the frames score */
	.frame-pts {
		flex-shrink: 0;
		padding: 2px 12px;
		border-radius: 8px;
		background: rgb(255 255 255 / 0.14);
		font-family: 'Manrope', 'Inter', sans-serif;
		font-weight: 800;
		font-variant-numeric: tabular-nums;
	}
	.score {
		display: grid;
		place-items: center;
		font-family: 'Manrope', 'Inter', sans-serif;
		font-size: 46px;
		font-weight: 800;
		font-variant-numeric: tabular-nums;
		background: #fff;
		color: #0c100e;
	}
	.race {
		display: flex;
		flex-direction: column;
		justify-content: center;
		align-items: center;
		background: var(--accent, #f8c045);
		color: var(--accent-ink, #000);
		font-size: 16px;
		font-weight: 700;
		letter-spacing: 0.06em;
		text-transform: uppercase;
		line-height: 1.25;
	}
	.race small {
		font-size: 13px;
		font-weight: 500;
		opacity: 0.85;
		text-transform: none;
	}
	.break {
		width: 14px;
		height: 14px;
		border-radius: 50%;
		background: rgb(255 255 255 / 0.15);
		flex: none;
	}
	.break.on {
		background: var(--accent, #f8c045);
		box-shadow: 0 0 10px var(--accent, #f8c045);
	}
	.meta,
	.banner {
		margin-top: 8px;
		padding: 5px 20px;
		border-radius: 999px;
		background: rgb(8 8 8 / 0.88);
		font-size: 17px;
		font-weight: 500;
		max-width: 100%;
		white-space: nowrap;
		overflow: hidden;
		text-overflow: ellipsis;
		box-sizing: border-box;
	}
	.banner {
		margin-top: 0;
		margin-bottom: 8px;
		background: var(--accent, #f8c045);
		color: var(--accent-ink, #0c100e);
		font-size: 22px;
		font-weight: 800;
		text-transform: uppercase;
		letter-spacing: 0.08em;
	}

	/* Less room: a 960x1080 source, or a pane of the split all-tables overlay */
	@container (max-width: 1000px) {
		.teams {
			font-size: 18px;
		}
		.team {
			min-width: 0;
			padding: 5px 12px;
		}
		.team-score {
			padding: 5px 12px;
		}
		.team-sep {
			font-size: 11px;
		}
		.main {
			grid-template-columns: minmax(0, 1fr) 68px 112px 68px minmax(0, 1fr);
			height: 64px;
			border-radius: 12px;
		}
		.main.no-score {
			grid-template-columns: minmax(0, 1fr) 112px minmax(0, 1fr);
		}
		.players {
			gap: 14px;
			padding: 6px 16px;
			font-size: 18px;
		}
		.game {
			font-size: 13px;
		}
		.name {
			gap: 10px;
			padding: 0 14px;
			font-size: 24px;
		}
		.score {
			font-size: 38px;
		}
		.race {
			font-size: 13px;
			letter-spacing: 0.04em;
		}
		.race small {
			font-size: 11px;
		}
		.break {
			width: 11px;
			height: 11px;
		}
		.meta {
			font-size: 15px;
			padding: 4px 16px;
		}
		.banner {
			font-size: 18px;
		}
	}
	/* Small panes, e.g. 3 or more tables side by side */
	@container (max-width: 640px) {
		.teams {
			font-size: 15px;
		}
		.team,
		.team-score {
			padding: 4px 10px;
		}
		.main {
			grid-template-columns: minmax(0, 1fr) 50px 84px 50px minmax(0, 1fr);
			height: 52px;
			border-radius: 10px;
		}
		.main.no-score {
			grid-template-columns: minmax(0, 1fr) 84px minmax(0, 1fr);
		}
		.players {
			gap: 10px;
			max-width: calc(100% - 20px);
			padding: 4px 12px;
			font-size: 15px;
		}
		.game {
			font-size: 11px;
		}
		.name {
			gap: 8px;
			padding: 0 10px;
			font-size: 18px;
		}
		.score {
			font-size: 30px;
		}
		.race {
			font-size: 11px;
			letter-spacing: 0.02em;
		}
		.race small {
			font-size: 10px;
		}
		.break {
			width: 9px;
			height: 9px;
		}
		.meta {
			font-size: 13px;
		}
		.banner {
			font-size: 15px;
			padding: 4px 14px;
		}
	}
</style>
