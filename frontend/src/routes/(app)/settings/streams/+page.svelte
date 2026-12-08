<!--
  The club's YouTube channel: Pool TV looks for its live streams by itself and
  shows each one on its table (scoring screen, public page). Here the club sees
  what is on air and moves a stream to another table when the title does not say.
-->
<script lang="ts">
	import { api } from '#lib/api.ts';
	import { errorMessage } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import { live } from '#lib/live.svelte.ts';
	import type { LiveStream, PoolTable } from '#lib/types.ts';
	import { accountSettings } from '../account.svelte.ts';

	const settings = accountSettings();
	const s = settings.state;

	let channel = $state('');
	let streams = $state<LiveStream[]>([]);
	let checkedAt = $state<string | null>(null);
	let tables = $state<PoolTable[]>([]);
	let busy = $state(false);

	const yt = $derived(s.account?.youtube);
	const tableName = (id: number) => tables.find((x) => x.id === id)?.name ?? '';

	async function loadStreams() {
		try {
			const data = await api<{ checked_at: string | null; streams: LiveStream[] }>('/live_streams');
			streams = data.streams;
			checkedAt = data.checked_at;
		} catch {
			/* the list stays as it was */
		}
	}

	$effect(() => {
		settings.load();
		loadStreams();
		api<PoolTable[]>('/pool_tables').then((x) => (tables = x)).catch(() => {});
		// A stream that starts or ends goes out with the tables
		let timer: ReturnType<typeof setTimeout>;
		const off = live.on((msg) => {
			if (msg.type !== 'table') return;
			clearTimeout(timer);
			timer = setTimeout(loadStreams, 300);
		}, loadStreams);
		return () => {
			clearTimeout(timer);
			off();
		};
	});

	async function saveChannel(value: string) {
		busy = true;
		const ok = await settings.run(() => api('/account', { method: 'PATCH', body: { youtube_channel: value } }));
		busy = false;
		if (ok) {
			channel = '';
			await loadStreams();
		}
	}

	async function checkNow() {
		busy = true;
		s.error = '';
		try {
			const data = await api<{ checked_at: string | null; streams: LiveStream[] }>('/live_streams/check', { method: 'POST' });
			streams = data.streams;
			checkedAt = data.checked_at;
		} catch (e) {
			s.error = errorMessage(e);
		}
		busy = false;
	}

	async function moveStream(stream: LiveStream, value: string) {
		s.error = '';
		try {
			const data = await api<{ checked_at: string | null; streams: LiveStream[] }>(`/live_streams/${stream.id}`, {
				method: 'PATCH',
				body: { pool_table_id: value ? Number(value) : null }
			});
			streams = data.streams;
		} catch (e) {
			s.error = errorMessage(e);
		}
	}

	const time = (iso: string) => new Date(iso).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
</script>

<header class="mb-8">
	<p class="eyebrow mb-1">{t('settings.title')}</p>
	<h1 class="page-title">{t('settings.streams')}</h1>
</header>
{#if s.error}<p class="alert-error mb-4">{s.error}</p>{/if}

{#if s.account}
	<section class="card p-6">
		<p class="mb-5 text-xs text-gray-500">{t('streams.help')}</p>
		{#if yt && !yt.configured}
			<p class="mb-5 rounded-lg bg-gray-50 px-4 py-3 text-sm text-gray-600 ring-1 ring-gray-200">{t('streams.notConfigured')}</p>
		{/if}

		{#if yt?.channel_id}
			<div class="flex flex-wrap items-center gap-3">
				<span class="text-sm font-medium">{t('streams.connected', { name: yt.channel_name ?? yt.channel_id })}</span>
				<a class="text-xs text-gray-500 underline-offset-2 hover:underline" href="https://www.youtube.com/channel/{yt.channel_id}" target="_blank" rel="noopener">youtube.com ↗</a>
				<button class="link-danger ml-auto" disabled={busy} onclick={() => saveChannel('')}>{t('streams.removeChannel')}</button>
			</div>
		{:else}
			<form class="flex flex-wrap items-end gap-3" onsubmit={(e) => (e.preventDefault(), channel.trim() && saveChannel(channel.trim()))}>
				<label class="lbl min-w-64 flex-1">{t('streams.channel')}
					<input class="field" bind:value={channel} placeholder={t('streams.channelPh')} autocomplete="off" />
				</label>
				<button class="btn btn-primary" disabled={busy || !channel.trim()}>{t('streams.save')}</button>
			</form>
		{/if}
	</section>

	{#if yt?.channel_id}
		<section class="card mt-6 p-6">
			<div class="mb-4 flex flex-wrap items-center gap-3">
				<h2 class="font-display text-lg font-extrabold">{t('streams.onAir')}</h2>
				<span class="text-xs text-gray-500">{checkedAt ? t('streams.checkedAt', { time: time(checkedAt) }) : t('streams.never')}</span>
				<button class="btn btn-ghost btn-sm ml-auto" disabled={busy} onclick={checkNow}>{t('streams.checkNow')}</button>
			</div>

			{#if streams.length}
				<ul class="divide-y divide-gray-100">
					{#each streams as stream (stream.id)}
						<li class="flex flex-wrap items-center gap-4 py-3">
							<img src="https://i.ytimg.com/vi/{stream.video_id}/mqdefault.jpg" alt="" class="h-14 w-24 shrink-0 rounded-md bg-gray-100 object-cover" loading="lazy" />
							<div class="min-w-0 flex-1">
								<a class="block truncate font-medium hover:underline" href="https://www.youtube.com/watch?v={stream.video_id}" target="_blank" rel="noopener">{stream.title ?? stream.video_id}</a>
								<span class="block text-xs text-gray-500">
									{stream.table_ids.length ? t('streams.showsOn', { tables: stream.table_ids.map(tableName).join(', ') }) : t('streams.showsNowhere')}
								</span>
							</div>
							<label class="lbl w-56">{t('streams.table')}
								<select class="field" value={stream.pool_table_id ?? ''} onchange={(e) => moveStream(stream, e.currentTarget.value)}>
									<option value="">{t('streams.byTitle')}</option>
									{#each tables as table (table.id)}<option value={table.id}>{table.name}</option>{/each}
								</select>
							</label>
						</li>
					{/each}
				</ul>
			{:else}
				<p class="text-sm text-gray-500">{t('streams.none')}</p>
			{/if}
			<p class="mt-4 text-xs text-gray-500">{t('streams.titleHint')}</p>
		</section>
	{/if}
{/if}
