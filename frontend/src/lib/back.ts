// Where a page's ← goes: the page it was opened from (?from=/tournaments/12),
// else the given fallback. Only a path of this app is followed, never another site.
export function backHref(url: { searchParams: { get(name: string): string | null } }, fallback: string): string {
	const from = url.searchParams.get('from');
	return from && from.startsWith('/') && !from.startsWith('//') && !from.startsWith('/\\') ? from : fallback;
}

// A link that remembers the page it is opened from, for its ←
export const withFrom = (href: string, from: string) => `${href}?from=${encodeURIComponent(from)}`;
