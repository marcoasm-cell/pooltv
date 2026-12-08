<!--
  Plays (clips) of a match or a tournament. A tap opens YouTube's player for
  that stretch, one clip at a time; no player is loaded before that.
  caption: a second line per clip (e.g. the match); ondelete: signed-in pages.
-->
<script lang="ts">
	import { clipEmbedUrl } from '#lib/api.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import type { MatchClip } from '#lib/types.ts';

	type Clip = MatchClip & { caption?: string | null };
	let { clips, ondelete }: { clips: Clip[]; ondelete?: (clip: Clip) => unknown } = $props();

	let openId = $state<number | null>(null);
	// The open clip went away (deleted): close its player
	$effect(() => {
		if (openId !== null && !clips.some((c) => c.id === openId)) openId = null;
	});

	const time = (iso: string) => new Date(iso).toLocaleTimeString(undefined, { hour: '2-digit', minute: '2-digit', second: '2-digit' });
	const label = (clip: Clip) => clip.title || t('clips.at', { time: time(clip.created_at) });
	const length = (clip: Clip) => `${clip.end_seconds - clip.start_seconds} s`;
</script>

<ul class="divide-y divide-gray-100">
	{#each clips as clip (clip.id)}
		{@const open = openId === clip.id}
		<li class="py-2">
			<div class="flex items-center gap-3">
				<button class="flex min-w-0 flex-1 items-center gap-3 rounded-lg px-1 py-1 text-left transition hover:bg-gray-50"
					onclick={() => (openId = open ? null : clip.id)} aria-expanded={open}>
					<span class="grid h-9 w-9 shrink-0 place-items-center rounded-full {open ? 'bg-gray-950 text-gold-300' : 'bg-gray-100 text-gray-700'}" aria-hidden="true">
						{#if open}■{:else}▶{/if}
					</span>
					<span class="min-w-0 flex-1">
						<span class="block truncate font-semibold text-gray-900">{label(clip)}</span>
						<span class="block truncate text-xs text-gray-500">
							{#if clip.caption}{clip.caption} · {/if}{length(clip)}{#if clip.source === 'auto'} · {t('clips.auto')}{/if}
						</span>
					</span>
				</button>
				{#if ondelete}
					<button class="link-danger shrink-0 px-1 text-sm" onclick={() => confirm(t('clips.confirmDelete', { name: label(clip) })) && ondelete?.(clip)}>
						{t('common.delete')}
					</button>
				{/if}
			</div>
			{#if open}
				<div class="relative mt-2 aspect-video w-full overflow-hidden rounded-xl bg-black">
					<iframe class="absolute inset-0 h-full w-full" src={clipEmbedUrl(clip)} title={label(clip)} frameborder="0"
						allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
				</div>
			{/if}
		</li>
	{/each}
</ul>
