import type { Fixture } from '../types.ts';

const BRACKETS = ['winners', 'losers', 'grand_final', 'group'] as const;

/** Every fixture's game number (J1, J2…): winners bracket first, round by round, then losers and the final */
export function gameNumbers(fixtures: Fixture[]): Map<number, number> {
	const order = [...fixtures].sort(
		(a, b) => BRACKETS.indexOf(a.bracket) - BRACKETS.indexOf(b.bracket) || a.round - b.round || a.position - b.position
	);
	return new Map(order.map((f, i) => [f.id, i + 1]));
}

export type SlotSource = { kind: 'winner' | 'loser'; n: number };

/** Where an empty slot will be filled from: "winner of J3", "loser of J5". Key: `${fixtureId}:${side}` */
export function slotSources(fixtures: Fixture[], numbers: Map<number, number>): Map<string, SlotSource> {
	const sources = new Map<string, SlotSource>();
	for (const f of fixtures) {
		const n = numbers.get(f.id);
		if (!n) continue;
		if (f.winner_to_id && f.winner_to_slot) sources.set(`${f.winner_to_id}:${f.winner_to_slot}`, { kind: 'winner', n });
		if (f.loser_to_id && f.loser_to_slot) sources.set(`${f.loser_to_id}:${f.loser_to_slot}`, { kind: 'loser', n });
	}
	return sources;
}
