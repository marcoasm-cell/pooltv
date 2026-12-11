<!--
  Public referee page of one table, reached by the QR code of its scoring
  screen: the table management page, no sign-in, for that table's games only.
-->
<script lang="ts">
	import { page } from '$app/state';
	import TableManage from '#lib/components/TableManage.svelte';
	import { t } from '#lib/i18n/index.svelte.ts';

	const token = $derived(page.params.token!);
</script>

<svelte:head><title>{t('referee.title')}</title></svelte:head>

{#key token}
	<TableManage refereeToken={token} />
{/key}
