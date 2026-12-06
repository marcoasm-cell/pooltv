<!-- Logo: the Pool TV badge, a TV with an 8-ball and the name (static/logo.png, drawn from static/logo.svg) -->
<script lang="ts">
	let { size = 'md' }: { size?: 'md' | 'lg' } = $props();
</script>

<img src="/logo.png" alt="Pool TV" draggable="false"
	class="inline-block shrink-0 select-none {size === 'lg' ? 'h-36 w-36' : 'h-16 w-16'}" />
