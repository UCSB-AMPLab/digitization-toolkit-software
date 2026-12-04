// The answer of a repeated read that is applied only when it is the newest
// request's. A page that reads the same thing again (the Overview after a
// send) can have two reads in flight, and the network can answer the older
// one last; applied in arrival order, that older answer would put back what
// the newer one replaced.
//
// Each read asks for a ticket before it sends its request, and applies its
// answer only while the ticket is current: a later ticket makes every
// earlier one stale. No request is cancelled; a stale answer is dropped.
//
// Version: 0.4.1

export interface NewestRead {
	/** Called before a read sends its request; the function it returns says whether the read is still the newest. */
	ticket(): () => boolean;
}

export function newestRead(): NewestRead {
	let generation = 0;
	return {
		ticket() {
			const mine = ++generation;
			return () => mine === generation;
		}
	};
}
