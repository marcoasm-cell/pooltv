import { subscribe, type Channel, type LiveStatus } from './cable.ts';
import { session } from './session.svelte.ts';

type Listener = (msg: any) => void;

/**
 * One AccountChannel connection shared by every signed-in page (`live`); the
 * referee page makes its own on RefereeChannel. Pages register listeners with
 * `on`; `connected` drives the offline banner and blocks scoring while the
 * server cannot be reached.
 */
export class Live {
	status = $state<LiveStatus>('connecting');
	#listeners = new Set<Listener>();
	#reconnectListeners = new Set<() => void>();
	#stop: (() => void) | null = null;

	#channel: Channel;
	#params: Record<string, string>;
	#withSession: boolean;

	constructor(channel: Channel = 'AccountChannel', params: Record<string, string> = {}, withSession = true) {
		this.#channel = channel;
		this.#params = params;
		this.#withSession = withSession;
	}

	get connected() {
		return this.status === 'connected';
	}

	start() {
		this.stop();
		this.#stop = subscribe(this.#channel, this.#params, {
			sessionToken: this.#withSession ? session.token : null,
			onStatus: (s) => (this.status = s),
			onConnected: () => this.#reconnectListeners.forEach((fn) => fn()),
			onMessage: (msg) => this.#listeners.forEach((fn) => fn(msg))
		});
	}

	stop() {
		this.#stop?.();
		this.#stop = null;
	}

	/** Use inside $effect: returns the unsubscribe function */
	on(listener: Listener, onReconnect?: () => void) {
		this.#listeners.add(listener);
		if (onReconnect) this.#reconnectListeners.add(onReconnect);
		return () => {
			this.#listeners.delete(listener);
			if (onReconnect) this.#reconnectListeners.delete(onReconnect);
		};
	}
}

export const live = new Live();
