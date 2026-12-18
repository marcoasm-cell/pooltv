<!-- Managing one table, for the club's owners (see TableManage) -->
<script lang="ts">
	import { page } from '$app/state';
	import TableManage from '#lib/components/TableManage.svelte';

	const tableId = $derived(Number(page.params.id));
</script>

{#key tableId}
	<TableManage {tableId} />
{/key}
