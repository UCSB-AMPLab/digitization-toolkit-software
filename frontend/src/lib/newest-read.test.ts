// newestRead: a later ticket makes every earlier one stale, whatever order
// the answers come back in.
//
// Version: 0.4.1
import { describe, expect, it } from 'vitest';
import { newestRead } from './newest-read';

describe('newestRead', () => {
	it('keeps only the newest ticket current', () => {
		const reads = newestRead();
		const first = reads.ticket();
		expect(first()).toBe(true);
		const second = reads.ticket();
		expect(first()).toBe(false);
		expect(second()).toBe(true);
	});

	it('keeps its tickets apart from another reader', () => {
		const a = newestRead();
		const b = newestRead();
		const ticket = a.ticket();
		b.ticket();
		expect(ticket()).toBe(true);
	});
});
