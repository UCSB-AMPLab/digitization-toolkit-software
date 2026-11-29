// Version: 0.3.0

import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { STORAGE_KEYS, readStored, removeStored, writeStored } from './storage-keys';

const NEW = 'captua_activity_view';
const OLD = 'dtk_activity_view';

describe('storage-keys', () => {
	let store: Record<string, string>;

	beforeEach(() => {
		store = {};
		vi.stubGlobal('localStorage', {
			getItem: (k: string) => (k in store ? store[k] : null),
			setItem: (k: string, v: string) => {
				store[k] = v;
			},
			removeItem: (k: string) => {
				delete store[k];
			}
		});
	});

	afterEach(() => {
		vi.unstubAllGlobals();
	});

	it('reads the new key when only it is present', () => {
		store[NEW] = 'reviews';
		expect(readStored(NEW)).toBe('reviews');
		expect(OLD in store).toBe(false);
	});

	it('does not read an old dtk_ key, nor copy it', () => {
		store[OLD] = 'captures';
		expect(readStored(NEW)).toBeNull();
		expect(store).toEqual({ [OLD]: 'captures' });
	});

	it('returns null when neither is present', () => {
		expect(readStored(NEW)).toBeNull();
		expect(Object.keys(store)).toEqual([]);
	});

	it('returns null when reading throws', () => {
		vi.stubGlobal('localStorage', {
			getItem: () => {
				throw new Error('storage disabled');
			},
			setItem: () => {
				throw new Error('storage disabled');
			},
			removeItem: () => {
				throw new Error('storage disabled');
			}
		});
		expect(readStored(NEW)).toBeNull();
		expect(writeStored(NEW, 'x')).toBe(false);
		expect(() => removeStored(NEW)).not.toThrow();
	});

	it('writes the new key only', () => {
		expect(writeStored(NEW, 'reviews')).toBe(true);
		expect(store).toEqual({ [NEW]: 'reviews' });
	});

	it('removes the key, and leaves an old dtk_ key alone', () => {
		store[NEW] = 'a';
		store[OLD] = 'b';
		removeStored(NEW);
		expect(store).toEqual({ [OLD]: 'b' });
	});

	it('derives the per-user tour key', () => {
		expect(STORAGE_KEYS.tourSeen(7)).toBe('captua_tour_visto:7');
		store['captua_tour_visto:7'] = '2026-10-01T00:00:00Z';
		expect(readStored(STORAGE_KEYS.tourSeen(7))).toBe('2026-10-01T00:00:00Z');
	});
});
