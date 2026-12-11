<!--
  A shot seen from above: the table as the camera shows it, the path of every ball that
  moved and, when time is given (a second of the video), where each ball was then. The
  part of a path already rolled is drawn stronger; stretches where a player hid the ball,
  or where it went too fast to be followed for sure (a break), are dotted. Balls have
  the colour they were filmed with; striped ones a white band. A potted ball goes into
  its pocket and is gone. In a break (balls with blind) there is no path from the contact
  until the balls spread out: there the tracker mixes them up. Until then the rack balls
  are grey (which one is which is not known) and, during it, not drawn. The cue ball's
  way to the rack comes as a ball of its own (approach), gone at the contact. A ball the
  tracker lost (lost) is gone from then; the piece of track it goes on as appears only
  when it was found again; and a way too long to guess is not drawn.
  Where a ball stopped being seen (a player over it: covered; or lost) there is a dashed
  circle; while the video plays, a ball not seen is see-through, with that circle, and a
  note over the table says why (covered by a player, too fast, out of sight). What covered
  it (covers: a player's arm, head, as it falls on the cloth) is a shadow over the table.
-->
<script lang="ts">
	import { t as tr } from '#lib/i18n/index.svelte.ts';
	import type { ShotBall, ShotCover } from '#lib/types.ts';

	let {
		balls,
		covers = [],
		tableCm,
		time = null,
		class: cls = ''
	}: { balls: ShotBall[]; covers?: ShotCover[]; tableCm: [number, number]; time?: number | null; class?: string } = $props();

	const BALL_R = 2.86;
	const RAIL = 9;
	// Muted colours, one per ball; the cue ball is white
	const COLOURS = ['#c9a227', '#b46a5c', '#5b8db8', '#6f9a72', '#8a74b0', '#b08a5b', '#5f9ea0', '#a36f8f'];
	const RACK_GREY = '#9aa0a6';
	const HIDDEN_GAP_S = 0.12;
	// Faster than this between two points: the camera (~24 images a second) cannot follow it for sure
	const UNSURE_CMS = 350;

	const w = $derived(tableCm[0]);
	const h = $derived(tableCm[1]);
	const pockets = $derived.by(() => {
		const long = w >= h;
		const mids = long ? [[w / 2, 0], [w / 2, h]] : [[0, h / 2], [w, h / 2]];
		return [[0, 0], [w, 0], [0, h], [w, h], ...mids];
	});

	const colourOf = (ball: ShotBall, i: number) => ball.rgb ?? (ball.cue ? '#f4f4f2' : COLOURS[i % COLOURS.length]);
	// Dark balls (the black, the blues) drawn on the dark cloth: their path a little lighter
	function lineOf(hex: string) {
		const n = parseInt(hex.slice(1), 16);
		const [r, g, b] = [n >> 16, (n >> 8) & 255, n & 255];
		const lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
		if (lum >= 0.3) return hex;
		const mix = (c: number) => Math.round(c + (255 - c) * 0.45);
		return `rgb(${mix(r)}, ${mix(g)}, ${mix(b)})`;
	}

	// How the path goes from point k-1 to point k: seen; dotted (hidden for a moment, or too
	// fast to be followed for sure); or not drawn: across a break's blind moment, or a gap
	// too long or a jump too far to guess the way (the tracker lost the ball)
	const GUESS_MAX_S = 0.5;
	const GUESS_MAX_CM = 50;
	function link(points: ShotBall['points'], k: number, blind?: [number, number]): 'seen' | 'dotted' | 'none' {
		const [t, x, y] = points[k];
		const prev = points[k - 1];
		const dt = t - prev[0];
		const dist = Math.hypot(x - prev[1], y - prev[2]);
		if (blind && prev[0] <= blind[0] && t >= blind[1]) return 'none';
		const jump = dist / Math.max(dt, 1e-3) > UNSURE_CMS;
		if (dt <= HIDDEN_GAP_S && !jump) return 'seen';
		return dt > GUESS_MAX_S || dist > GUESS_MAX_CM ? 'none' : 'dotted';
	}

	// A break's blind moment: the tracker mixes the balls up there, it is not a ball hidden
	const acrossBlind = (b: ShotBall, k: number) => !!b.blind && b.points[k - 1][0] <= b.blind[0] && b.points[k][0] >= b.blind[1];

	// Why a ball was not seen: a player over it; too fast for the camera; or not known (out of sight)
	type Why = 'covered' | 'fast' | 'lost';
	const coveredIn = (b: ShotBall, t0: number, t1: number) => !!b.covered?.some(([a, z]) => a <= t1 && z >= t0);
	// The stretches a ball was not seen: from t0 (last seen, at x, y) to t1 (seen again; or
	// never, a lost ball); dotted: its way there is drawn (a guess), else it is not known
	type Unseen = { t0: number; t1: number; x: number; y: number; why: Why; dotted: boolean };
	function unseen(b: ShotBall): Unseen[] {
		const out: Unseen[] = [];
		if (b.approach) return out;
		const p = b.points;
		for (let k = 1; k < p.length; k++) {
			const how = link(p, k, b.blind);
			// (a potted ball's last point is the pocket, put there: not a ball hidden)
			if (how === 'seen' || acrossBlind(b, k) || (b.potted && k === p.length - 1)) continue;
			const [t0, x, y] = p[k - 1];
			const t1 = p[k][0];
			const why: Why = coveredIn(b, t0, t1) ? 'covered' : t1 - t0 <= HIDDEN_GAP_S ? 'fast' : 'lost';
			out.push({ t0, t1, x, y, why, dotted: how === 'dotted' });
		}
		if (b.lost && !b.potted) {
			const [t0, x, y] = p[p.length - 1];
			out.push({ t0, t1: Infinity, x, y, why: coveredIn(b, t0, Infinity) ? 'covered' : 'lost', dotted: false });
		}
		return out;
	}

	// Seen stretches (polylines) and hidden ones (straight dotted lines between them)
	function pieces(points: ShotBall['points'], blind?: [number, number]) {
		const seen: [number, number][][] = [];
		const hidden: [[number, number], [number, number]][] = [];
		let run: [number, number][] = [];
		points.forEach(([, x, y], k) => {
			const how = k > 0 ? link(points, k, blind) : 'seen';
			if (how !== 'seen') {
				if (how === 'dotted') hidden.push([[points[k - 1][1], points[k - 1][2]], [x, y]]);
				if (run.length) seen.push(run);
				run = [];
			}
			run.push([x, y]);
		});
		if (run.length) seen.push(run);
		return { seen, hidden };
	}

	// The segment [k-1, k] of the points around time t (0: before the first, n: after the last)
	function segment(points: ShotBall['points'], t: number) {
		let k = 0;
		while (k < points.length && points[k][0] <= t) k++;
		return k;
	}

	// Where the ball was at time t (between the two nearest points)
	function at(points: ShotBall['points'], t: number): [number, number] {
		if (t <= points[0][0]) return [points[0][1], points[0][2]];
		const last = points[points.length - 1];
		if (t >= last[0]) return [last[1], last[2]];
		let lo = 0;
		let hi = points.length - 1;
		while (hi - lo > 1) {
			const mid = (lo + hi) >> 1;
			if (points[mid][0] <= t) lo = mid;
			else hi = mid;
		}
		const [t0, x0, y0] = points[lo];
		const [t1, x1, y1] = points[hi];
		const f = t1 > t0 ? (t - t0) / (t1 - t0) : 0;
		return [x0 + (x1 - x0) * f, y0 + (y1 - y0) * f];
	}

	const drawn = $derived(
		balls
			.filter((b) => b.points.length > 0)
			.map((b, i) => {
				const colour = colourOf(b, i);
				return { ball: b, colour, line: lineOf(colour), unseen: unseen(b), ...pieces(b.points, b.blind) };
			})
	);
	// The stripe: the part of the ball between y - h and y + h
	function band(x: number, y: number) {
		const h = BALL_R * 0.5;
		const w = Math.sqrt(BALL_R * BALL_R - h * h);
		return `M${x - w},${y - h} L${x + w},${y - h} A${BALL_R},${BALL_R} 0 0 1 ${x + w},${y + h} L${x - w},${y + h} A${BALL_R},${BALL_R} 0 0 1 ${x - w},${y - h} Z`;
	}
	const line = (pts: [number, number][]) => pts.map(([x, y]) => `${x.toFixed(1)},${y.toFixed(1)}`).join(' ');
	// The rolled part of the path up to time t: its seen runs only
	const rolled = (b: ShotBall, t: number) => {
		const runs: [number, number][][] = [[]];
		b.points.forEach((p, k) => {
			if (p[0] > t) return;
			if (k > 0 && link(b.points, k, b.blind) !== 'seen') runs.push([]);
			runs[runs.length - 1].push([p[1], p[2]]);
		});
		const k = segment(b.points, t);
		if (k > 0 && k < b.points.length && link(b.points, k, b.blind) === 'seen') runs[runs.length - 1].push(at(b.points, t));
		return runs.filter((r) => r.length > 1);
	};
	// The first moment of the shot: a ball whose track starts well after it was lost by the
	// tracker before (it is another piece of one of the others)
	const shotStart = $derived(Math.min(...balls.filter((b) => b.points.length).map((b) => b.points[0][0])));
	const late = (b: ShotBall) => b.points[0][0] > shotStart + 0.3;
	// A rack ball before the break is known only as "a ball there"
	const racked = (b: ShotBall, t: number | null) =>
		!!b.blind && !b.cue && b.points[0][0] <= b.blind[0] && (t === null || t <= b.blind[0]);
	// Not drawn while the tracker mixes the balls up, nor (a ball first told apart only after
	// it) before it was seen: it was somewhere in the rack
	// Also not drawn: a lost ball after it was lost, a late one before it was found, and
	// while its way is not known
	const blinded = (b: ShotBall, t: number | null) => {
		const first = b.points[0][0];
		const last = b.points[b.points.length - 1][0];
		if (t === null) return late(b);
		if (b.blind && t > b.blind[0] && t < b.blind[1]) return true;
		if (late(b) && t < first) return true;
		if ((b.lost || b.approach) && t > last) return true;
		const k = segment(b.points, t);
		return k > 0 && k < b.points.length && link(b.points, k, b.blind) === 'none';
	};
	// The stretch a ball is not seen at time t, if any (not before it was first found)
	const unseenAt = (u: Unseen[], t: number | null) => (t === null ? null : (u.find((g) => g.t0 < t && t < g.t1) ?? null));
	// The marks drawn when not playing: where a ball went under a player, or out of sight for good
	const marked = (u: Unseen[]) => u.filter((g) => g.why === 'covered' || !g.dotted);
	// What covered the table at time t: the nearest shape kept (they come every ~0.2 s)
	const COVER_NEAR_S = 0.25;
	const cover = $derived.by(() => {
		if (time === null) return null;
		let best: ShotCover | null = null;
		for (const c of covers) {
			const off = Math.abs(c[0] - time);
			if (off <= COVER_NEAR_S && (!best || off < Math.abs(best[0] - time))) best = c;
		}
		return best;
	});
	// Over the table while playing: why the balls not seen are not seen
	const ORDER: Why[] = ['covered', 'fast', 'lost'];
	const notes = $derived.by(() => {
		if (time === null) return [];
		const whys = new Set(drawn.map((d) => unseenAt(d.unseen, time)?.why).filter((w) => !!w));
		return ORDER.filter((w) => whys.has(w)).map((w) => tr(`tracker.unseen.${w}`));
	});
</script>

{#snippet ball(b: ShotBall, colour: string, x: number, y: number, opacity: number)}
	<g {opacity}>
		{#if b.striped}
			<!-- white ball, coloured band across -->
			<circle cx={x} cy={y} r={BALL_R} fill="#f4f4f2" />
			<path d={band(x, y)} fill={colour} />
		{:else}
			<circle cx={x} cy={y} r={BALL_R} fill={colour} />
		{/if}
		<circle cx={x} cy={y} r={BALL_R} fill="none" stroke="#111" stroke-opacity="0.45" stroke-width="0.35" />
	</g>
{/snippet}

{#snippet ghost(b: ShotBall, colour: string, line: string, x: number, y: number, why: Why)}
	<!-- a ball not seen: see-through, a dashed circle around -->
	<g>
		<title>{tr(`tracker.unseen.${why}`)}</title>
		{@render ball(b, colour, x, y, 0.3)}
		<circle cx={x} cy={y} r={BALL_R + 1} fill="none" stroke={line} stroke-opacity="0.8" stroke-width="0.45" stroke-dasharray="1.1 0.9" />
	</g>
{/snippet}

<div class="relative">
	<svg class="block h-auto w-full {cls}" viewBox="{-RAIL} {-RAIL} {w + 2 * RAIL} {h + 2 * RAIL}" role="img" aria-label="Mesa">
		<rect x={-RAIL} y={-RAIL} width={w + 2 * RAIL} height={h + 2 * RAIL} rx="5" fill="#26292d" />
		<rect x="0" y="0" width={w} height={h} fill="#34505a" />
		{#each pockets as [x, y], k (k)}
			<circle cx={x} cy={y} r="5.5" fill="#15171a" />
		{/each}
		<!-- Diamonds -->
		{#each [1, 2, 3, 5, 6, 7] as k (k)}
			<circle cx={(w * k) / 8} cy={-RAIL / 2} r="0.9" fill="#8b8f94" />
			<circle cx={(w * k) / 8} cy={h + RAIL / 2} r="0.9" fill="#8b8f94" />
		{/each}
		{#each [1, 2, 3] as k (k)}
			<circle cx={-RAIL / 2} cy={(h * k) / 4} r="0.9" fill="#8b8f94" />
			<circle cx={w + RAIL / 2} cy={(h * k) / 4} r="0.9" fill="#8b8f94" />
		{/each}

		{#if cover}
			<!-- what a player covered, as it falls on the cloth -->
			<g>
				<title>{tr('tracker.unseen.covered')}</title>
				{#each cover[1] as poly, k (k)}
					<polygon points={line(poly)} fill="#0b0d10" fill-opacity="0.35" stroke="#e6e8ea" stroke-opacity="0.35" stroke-width="0.4" stroke-linejoin="round" />
				{/each}
			</g>
		{/if}

		{#each drawn as d (d.ball.id)}
			{#each d.seen as run, k (k)}
				<polyline points={line(run)} fill="none" stroke={d.line} stroke-opacity={time === null ? 0.9 : 0.3} stroke-width="0.9" stroke-linejoin="round" stroke-linecap="round" />
			{/each}
			{#each d.hidden as [a, b], k (k)}
				<line x1={a[0]} y1={a[1]} x2={b[0]} y2={b[1]} stroke={d.line} stroke-opacity="0.55" stroke-width="0.8" stroke-dasharray="0.6 2.2" stroke-linecap="round" />
			{/each}
			{#if time !== null}
				{#each rolled(d.ball, time) as done, k (k)}
					<polyline points={line(done)} fill="none" stroke={d.line} stroke-width="1.1" stroke-linejoin="round" stroke-linecap="round" />
				{/each}
			{/if}
		{/each}

		{#if time === null}
			{#each drawn as d (d.ball.id)}
				{#each marked(d.unseen) as g, k (k)}
					<circle cx={g.x} cy={g.y} r={BALL_R + 1} fill="none" stroke={d.line} stroke-opacity="0.7" stroke-width="0.45" stroke-dasharray="1.1 0.9">
						<title>{tr(`tracker.unseen.${g.why}`)}</title>
					</circle>
				{/each}
			{/each}
		{/if}

		{#each drawn as d (d.ball.id)}
			{@const end = d.ball.points[d.ball.points.length - 1]}
			{@const gone = d.ball.potted && time !== null && time >= end[0]}
			{@const gap = unseenAt(d.unseen, time)}
			{#if gap && time !== null && !(d.ball.blind && time > d.ball.blind[0] && time < d.ball.blind[1])}
				{@const [x, y] = gap.dotted ? at(d.ball.points, time) : [gap.x, gap.y]}
				{@render ghost(d.ball, racked(d.ball, time) ? RACK_GREY : d.colour, d.line, x, y, gap.why)}
			{:else if !gone && !blinded(d.ball, time)}
				{@const [x, y] = time === null ? [d.ball.points[0][1], d.ball.points[0][2]] : at(d.ball.points, time)}
				{#if racked(d.ball, time)}
					{@render ball({ ...d.ball, striped: false }, RACK_GREY, x, y, time === null ? 0.55 : 0.9)}
				{:else}
					{@render ball(d.ball, d.colour, x, y, time === null ? 0.55 : 1)}
				{/if}
			{/if}
			{#if d.ball.potted && (time === null || gone)}
				<!-- in the pocket -->
				<circle cx={end[1]} cy={end[2]} r={BALL_R + 1.2} fill="none" stroke={d.line} stroke-width="0.8" />
			{:else if time === null && !d.ball.approach && !d.ball.lost}
				{@render ball(d.ball, d.colour, end[1], end[2], 1)}
			{/if}
		{/each}
	</svg>
	{#if notes.length}
		<p class="pointer-events-none absolute top-2 left-2 rounded bg-black/55 px-2 py-0.5 text-xs text-white/90">{notes.join(' · ')}</p>
	{/if}
</div>
