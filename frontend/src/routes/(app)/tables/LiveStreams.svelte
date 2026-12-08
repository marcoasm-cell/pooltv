<!--
  The club's YouTube lives, and the tables each one shows. One live may show
  several tables; a table is on one live at most, so ticking it here moves it
  from any other live. ?live=<id> in the URL opens that live for editing.
-->
<script lang="ts">
	import { page } from '$app/state';
	import { deleteLiveStream, listLiveStreams, refreshLiveStream, saveLiveStream } from '#lib/api.ts';
	import { errorMessage } from '#lib/format.ts';
	import { t } from '#lib/i18n/index.svelte.ts';
	import type { LiveStream, PoolTable } from '#lib/types.ts';

	let { tables, onchange }: { tables: PoolTable[]; onchange: () => unknown } = $props();

	let lives = $state<LiveStream[]>([]);
	let error = $state('');
	let notice = $state('');
	let busy = $state(false);

	// The form: null when closed, 0 for a new live, else the id of the live edited
	let editing = $state<number | null>(null);
	let url = $state('');
	let name = $state('');
	let startedAt = $state('');
	let delay = $state(0);
	let tableIds = $state<number[]>([]);

	async function load() {
		lives = await listLiveStreams();
	}
	$effect(() => {
		load()
			.then(() => {
				const id = Number(page.url.searchParams.get('live'));
				const live = lives.find((l) => l.id === id);
				if (live) edit(live);
			})
			.catch((e) => (error = errorMessage(e)));
	});

	// <input type="datetime-local"> works in local time, to the second
	const pad = (n: number) => String(n).padStart(2, '0');
	function toLocalInput(iso: string | null) {
		if (!iso) return '';
		const d = new Date(iso);
		return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
	}
	const fromLocalInput = (value: string) => (value ? new Date(value).toISOString() : null);
	const time = (iso: string) => new Date(iso).toLocaleString(undefined, { dateStyle: 'short', timeStyle: 'medium' });

	function edit(live: LiveStream | null) {
		editing = live?.id ?? 0;
		url = live?.url ?? '';
		name = live?.name ?? '';
		startedAt = toLocalInput(live?.started_at ?? null);
		delay = live?.delay_seconds ?? 0;
		tableIds = [...(live?.pool_table_ids ?? [])];
		error = notice = '';
	}

	async function run(fn: () => Promise<unknown>) {
		busy = true;
		error = notice = '';
		try {
			await fn();
			await Promise.all([load(), onchange()]);
		} catch (e) {
			error = errorMessage(e);
		} finally {
			busy = false;
		}
	}

	const save = (e: SubmitEvent) => {
		e.preventDefault();
		run(async () => {
			await saveLiveStream(
				{ url, name: name.trim(), started_at: fromLocalInput(startedAt), delay_seconds: Number(delay) || 0, pool_table_ids: tableIds },
				editing || undefined
			);
			editing = null;
		});
	};

	const refresh = (live: LiveStream) =>
		run(async () => {
			const updated = await refreshLiveStream(live.id);
			if (updated.youtube_answered === false) notice = t('lives.noAnswer');
			// The form open on this live shows the new start time
			if (editing === live.id) startedAt = toLocalInput(updated.started_at);
		});

	const remove = (live: LiveStream) =>
		confirm(t('lives.confirmDelete', { name: live.name })) &&
		run(async () => {
			await deleteLiveStream(live.id);
			if (editing === live.id) editing = null;
		});

	// The live another table is on, to say a tick moves it here
	const otherLive = (table: PoolTable) => (table.live_stream && table.live_stream.id !== editing ? table.live_stream : null);
	const tableNames = (live: LiveStream) =>
		tables.filter((tb) => live.pool_table_ids.includes(tb.id)).map((tb) => tb.name).join(', ') || t('lives.noTables');

	function status(live: LiveStream) {
		if (live.ended_at) return { label: t('lives.ended'), cls: 'bg-gray-100 text-gray-600' };
		if (live.started_at) return { label: t('lives.onAir'), cls: 'badge-live' };
		return { label: t('lives.waiting'), cls: 'bg-gold-100 text-gold-700' };
	}
</script>

<section class="card mt-8 p-5">
	<div class="mb-2 flex flex-wrap items-center gap-2">
		<h2 class="text-lg">{t('lives.title')}</h2>
		{#if editing === null}
			<button class="btn btn-primary btn-sm ml-auto" onclick={() => edit(null)}>{t('lives.add')}</button>
		{/if}
	</div>
	<p class="mb-4 max-w-2xl text-sm text-gray-600">{t('lives.help')}</p>
	{#if error}<p class="alert-error mb-3">{error}</p>{/if}
	{#if notice}<p class="mb-3 text-sm text-gray-600">{notice}</p>{/if}

	{#if lives.length}
		<ul class="mb-4 divide-y divide-gray-100">
			{#each lives as live (live.id)}
				{@const s = status(live)}
				<li class="flex flex-wrap items-center gap-x-3 gap-y-1 py-3" id="live-{live.id}">
					<div class="min-w-0 flex-1">
						<p class="flex flex-wrap items-center gap-2 font-semibold">
							{live.name}
							<span class="badge {s.cls}">{s.label}</span>
						</p>
						<p class="text-sm text-gray-600">
							{tableNames(live)}
							{#if live.started_at}· {t('lives.startedAt', { time: time(live.started_at) })}{/if}
							{#if live.delay_seconds}· {t('lives.delayShort', { n: live.delay_seconds })}{/if}
						</p>
					</div>
					<a class="btn btn-ghost btn-sm" href={live.url} target="_blank" rel="noopener">YouTube ↗</a>
					<button class="btn btn-ghost btn-sm" disabled={busy} onclick={() => refresh(live)}>{t('lives.refresh')}</button>
					<button class="btn btn-ghost btn-sm" onclick={() => edit(live)}>{t('tables.edit')}</button>
					<button class="link-danger px-1" disabled={busy} onclick={() => remove(live)}>{t('common.delete')}</button>
				</li>
			{/each}
		</ul>
	{:else if editing === null}
		<p class="mb-2 text-sm text-gray-500">{t('lives.none')}</p>
	{/if}

	{#if editing !== null}
		<form class="space-y-3 rounded-xl border border-gray-200 bg-gray-50 p-4" onsubmit={save}>
			<h3 class="font-semibold">{editing ? t('lives.editTitle') : t('lives.newTitle')}</h3>
			<label class="block text-sm">
				<span class="mb-1 block text-gray-600">{t('lives.url')}</span>
				<input class="field w-full" type="text" inputmode="url" bind:value={url} required placeholder="https://www.youtube.com/live/…" />
			</label>
			<label class="block text-sm">
				<span class="mb-1 block text-gray-600">{t('common.name')}</span>
				<input class="field w-full" bind:value={name} placeholder={t('lives.namePh')} />
			</label>
			<div class="flex flex-wrap gap-3">
				<label class="block text-sm">
					<span class="mb-1 block text-gray-600">{t('lives.startedAtLabel')}</span>
					<input class="field" type="datetime-local" step="1" bind:value={startedAt} />
				</label>
				<label class="block text-sm">
					<span class="mb-1 block text-gray-600">{t('lives.delay')}</span>
					<input class="field w-28" type="number" step="1" bind:value={delay} />
				</label>
			</div>
			<p class="text-xs text-gray-500">{t('lives.startHelp')}</p>
			<fieldset class="text-sm">
				<legend class="mb-1 text-gray-600">{t('lives.tables')}</legend>
				<div class="flex flex-wrap gap-x-4 gap-y-1">
					{#each tables as table (table.id)}
						{@const other = otherLive(table)}
						<label class="flex items-center gap-1.5">
							<input type="checkbox" value={table.id} bind:group={tableIds} />
							{table.name}
							{#if other}<span class="text-gray-500">{t('lives.onOther', { name: other.name })}</span>{/if}
						</label>
					{/each}
				</div>
			</fieldset>
			<div class="flex gap-2">
				<button class="btn btn-primary btn-sm" disabled={busy}>{t('tables.save')}</button>
				<button type="button" class="btn btn-ghost btn-sm" onclick={() => (editing = null)}>{t('common.cancel')}</button>
			</div>
		</form>
	{/if}
</section>
