<!--
  Logo: the Pool TV name, its two O as pool balls and TV on a screen (static/logo.svg, for dark
  backgrounds). The symbol alone, as in the app icons, is static/logo-mark.svg.
-->
<script lang="ts">
	let { size = 'md' }: { size?: 'md' | 'lg' | 'overlay' } = $props();

	const HEIGHT = { md: 'h-5 min-[1100px]:h-7', lg: 'h-11', overlay: 'h-7 min-[1201px]:h-9' };
</script>

<img src="/logo.svg" alt="Pool TV" width="606" height="104" draggable="false"
	class="inline-block w-auto max-w-none shrink-0 select-none {HEIGHT[size]}" />
