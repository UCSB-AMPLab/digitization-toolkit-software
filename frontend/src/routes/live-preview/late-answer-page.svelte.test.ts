// The capture screen's reads belong to the visit of the volume they started
// in (NEH-440). A read that answers after the operator has moved to another
// volume changes nothing there: the stem read again after a 409, the read of
// the volume on arrival, and the reads after a retake, in the guide or out
// of it. Every request is answered by a fetch mock keyed on the path, as in
// lens-af-page.svelte.test.ts; a read can be held until the test releases it.
//
// Version: 0.4.0
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { render } from 'vitest-browser-svelte';

const current = vi.hoisted(() => {
	const subs = new Set<(v: { url: URL }) => void>();
	return {
		url: '',
		subs,
		// Another volume on the same screen, as a navigation would give it.
		set(url: string) {
			this.url = url;
			for (const run of subs) run({ url: new URL(url) });
		}
	};
});
const BASE_URL = 'http://localhost/live-preview?projectId=2&collectionId=9';
const OTHER_URL = 'http://localhost/live-preview?projectId=2&collectionId=10';

vi.mock('$app/navigation', () => ({ goto: vi.fn() }));
vi.mock('$app/stores', () => ({
	page: {
		subscribe(run: (value: { url: URL }) => void) {
			run({ url: new URL(current.url) });
			current.subs.add(run);
			return () => current.subs.delete(run);
		}
	}
}));
vi.mock('$env/dynamic/public', () => ({ env: {} }));

import { authStore } from '$lib/stores/auth';
import { cameraStatus } from '$lib/stores/cameras';
import { recordFocusActivity } from '$lib/focus-check';
import { clearChord } from '$lib/capture-key';
import { resetUnit } from '$lib/unit-mode';
import { locale } from '$lib/i18n';
import { en } from '$lib/i18n/en';
import '../../app.css';
import LivePreview from './+page.svelte';

function json(body: unknown, status = 200) {
	return new Response(JSON.stringify(body), {
		status,
		headers: { 'Content-Type': 'application/json' }
	});
}

type Rec = {
	id: number;
	title: string;
	status: string;
	sequence: number;
	capture_mode: string;
	collection_id: number;
	images: {
		id: number;
		record_id: number;
		filename: string;
		file_path: string;
		format: string;
		role: string;
		is_current: boolean;
	}[];
	missing_side: string | null;
	missing_expected: string | null;
	missing_note: string | null;
	missing_request_id: string | null;
	closed_reason: string | null;
	closed_note: string | null;
};

function rec(id: number, sequence: number, volume = 9, status = 'captured'): Rec {
	return {
		id,
		title: `Par ${sequence}`,
		status,
		sequence,
		capture_mode: 'single',
		collection_id: volume,
		images: [
			{
				id: id * 10,
				record_id: id,
				filename: `${id * 10}.jpg`,
				file_path: `/${id * 10}`,
				format: 'jpg',
				role: 'single',
				is_current: true
			}
		],
		missing_side: null,
		missing_expected: null,
		missing_note: null,
		missing_request_id: null,
		closed_reason: null,
		closed_note: null
	};
}

const NOT_NEEDED = { needs_setup: false, reasons: [], confirmed_pair: { left: 'a', right: 'b' } };
const CARD_DONE = { enabled: true, needed: false, reason: null, status: 'present', sets: [] };

function deferred() {
	let release = () => {};
	const promise = new Promise<void>((resolve) => (release = resolve));
	return { promise, release };
}

const served = {
	records: [] as Rec[],
	captures: 0,
	// The next capture is refused with this detail and status 409.
	failNext: null as null | Record<string, unknown>,
	// Volumes the backend answers with no filename stem.
	stemless: new Set<number>(),
	// While set, a read of a volume, of the records or of the summary waits for it.
	holdVolume: null as Promise<void> | null,
	heldVolumeReads: 0,
	holdRecords: null as Promise<void> | null,
	heldRecordReads: 0,
	holdSummary: null as Promise<void> | null,
	heldSummaryReads: 0,
	// The summary's pending records of volume 9; failSummary answers 500.
	pending: [] as number[],
	failSummary: false
};

function serve() {
	return vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
		const url = new URL(String(input), 'http://localhost');
		const path = url.pathname;
		const method = (init as RequestInit | undefined)?.method ?? 'GET';
		if (path.endsWith('/system/unit'))
			return json({
				mode: 'offline',
				projectsEnabled: true,
				projectsShown: true,
				defaultProjectId: null,
				prerequisites: { backup: [], fisqua: [] },
				colourCardShots: true
			});
		if (path.endsWith('/cameras/setup')) return json(NOT_NEEDED);
		if (path.endsWith('/colour-card') && method === 'GET') return json(CARD_DONE);
		if (path.endsWith('/cameras/capabilities'))
			return json({ backend: 'gphoto2', live_preview: true, dslr_settings: false });
		if (path.includes('/cameras/preview/')) return new Response(null, { status: 404 });
		if (path.endsWith('/cameras/devices') || path.endsWith('/cameras/rescan'))
			return json([
				{
					index: 0,
					hardware_id: 'a',
					model: 'X',
					calibrated: false,
					role: 'left',
					role_confirmed: true
				},
				{
					index: 1,
					hardware_id: 'b',
					model: 'X',
					calibrated: false,
					role: 'right',
					role_confirmed: true
				}
			]);
		if (path.endsWith('/records/to-retake/summary')) {
			if (served.holdSummary) {
				served.heldSummaryReads++;
				await served.holdSummary;
			}
			if (served.failSummary) return json({ detail: 'boom' }, 500);
			const volumes = served.pending.length
				? [
						{
							collectionId: 9,
							projectId: 2,
							name: 'Tomo 9',
							filenameStem: 'co-9',
							pending: served.pending.length,
							total: served.pending.length,
							excluded: 0,
							firstPendingRecordId: served.pending[0],
							pendingRecordIds: served.pending
						}
					]
				: [];
			return json({
				pendingRecords: served.pending.length,
				volumes,
				turn: { state: served.pending.length ? 'recaptures' : 'free', unlockedBy: null }
			});
		}
		if (path.endsWith('/imports/digitisation-lists')) return json([]);
		if (/\/records\/\d+\/rejections$/.test(path)) return json([]);
		const volume = path.match(/\/collections\/(\d+)$/);
		if (volume && served.holdVolume) {
			served.heldVolumeReads++;
			await served.holdVolume;
		}
		if (volume) {
			const id = Number(volume[1]);
			return json({
				id,
				name: `Tomo ${id}`,
				project_id: 2,
				created_at: '2026-01-01T00:00:00',
				filename_stem: served.stemless.has(id) ? null : `co-${id}`,
				custom_attributes: null
			});
		}
		if (path.endsWith('/projects/2')) return json({ id: 2, name: 'AHR' });
		if (path.endsWith('/records/')) {
			const of = Number(url.searchParams.get('collection_id'));
			if (served.holdRecords) {
				served.heldRecordReads++;
				await served.holdRecords;
			}
			return json(served.records.filter((r) => r.collection_id === of));
		}
		if (path.endsWith('/cameras/capture') || path.endsWith('/cameras/capture/dual')) {
			const body = JSON.parse(String(init?.body ?? '{}')) as Record<string, unknown>;
			served.captures++;
			if (served.failNext !== null) {
				const detail = served.failNext;
				served.failNext = null;
				return json({ detail }, 409);
			}
			if (typeof body.record_id === 'number') {
				const target = served.records.find((r) => r.id === body.record_id)!;
				target.status = 'captured';
				served.pending = served.pending.filter((id) => id !== target.id);
				return json({ success: true, record_id: target.id, image_ids: [target.id * 10 + 1] });
			}
			const added = rec(700 + served.captures, 100 + served.captures);
			served.records.push(added);
			return json({ success: true, record_id: added.id, image_ids: [added.id * 10] });
		}
		return json([]);
	});
}

beforeEach(() => {
	locale.set('en');
	current.url = BASE_URL;
	served.records = [rec(41, 1), rec(43, 2), rec(51, 5, 10), rec(53, 6, 10)];
	served.captures = 0;
	served.failNext = null;
	served.stemless = new Set();
	served.holdVolume = null;
	served.heldVolumeReads = 0;
	served.holdRecords = null;
	served.heldRecordReads = 0;
	served.holdSummary = null;
	served.heldSummaryReads = 0;
	served.pending = [];
	served.failSummary = false;
	localStorage.clear();
	clearChord();
	resetUnit();
	cameraStatus.reportSuccess();
	authStore.setSession({
		id: 1,
		username: 'operator',
		email: null,
		role: 'operator',
		is_active: true
	});
	recordFocusActivity(1, Date.now() + 60 * 60 * 1000);
});

afterEach(() => {
	vi.restoreAllMocks();
	authStore.clearSession();
	resetUnit();
	localStorage.clear();
	cameraStatus.reportSuccess();
	document.querySelectorAll('[data-colour-card]').forEach((n) => n.remove());
});

const captureButton = () => document.querySelector('button.capture-btn') as HTMLButtonElement;
const stemBanner = () => document.querySelector('.needs-stem-banner');
const pausedPanel = () => document.querySelector('.guide-paused');
const windowText = () => document.querySelector('[role="dialog"]')?.textContent ?? '';
const thumbOf = (title: string) =>
	[...document.querySelectorAll<HTMLButtonElement>('.thumbnail-item')].find((b) =>
		b.getAttribute('aria-label')?.includes(title)
	);
const windowButton = (name: string) =>
	[...document.querySelectorAll<HTMLButtonElement>('[role="dialog"] button')].find(
		(b) => b.textContent?.trim().endsWith(name) && !b.disabled
	);
// Lets the screen act on an answer: enough for a read it would start to be sent.
const settle = () => new Promise((resolve) => setTimeout(resolve, 300));

async function screenReady() {
	await vi.waitFor(() => expect(captureButton()?.disabled).toBe(false));
}

// Opens the image window of the record shown as `title`.
async function openWindow(title: string) {
	await vi.waitFor(() => expect(thumbOf(title)?.disabled).toBe(false));
	thumbOf(title)!.click();
	await vi.waitFor(() => expect(windowButton(en.lvm_retake)).toBeTruthy());
}

// Retakes the record open in the image window.
async function retakeOpen() {
	windowButton(en.lvm_retake)!.click();
	await vi.waitFor(() => expect(windowButton(en.common_confirm)).toBeTruthy());
	windowButton(en.common_confirm)!.click();
}

describe('capture screen: an answer after a change of volume (NEH-440)', () => {
	it('the stem read again after a 409 does not mark the new volume as having no stem', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		const hold = deferred();
		served.holdVolume = hold.promise;
		served.failNext = { code: 'conflict', message: 'English' };
		captureButton().click();
		await vi.waitFor(() => expect(served.heldVolumeReads).toBeGreaterThan(0));
		// Volume 9 has lost its stem; the answer comes back after the change.
		served.stemless.add(9);
		current.set(OTHER_URL);
		// The attempt holds the gate until its read answers.
		served.holdVolume = null;
		hold.release();
		await screenReady();
		await settle();
		expect(stemBanner()).toBeNull();
		expect(captureButton().disabled).toBe(false);
	});

	it('the read of the volume on arrival does not mark the new volume as having no stem', async () => {
		served.stemless.add(9);
		const hold = deferred();
		served.holdVolume = hold.promise;
		serve();
		render(LivePreview);
		await vi.waitFor(() => expect(served.heldVolumeReads).toBeGreaterThan(0));
		current.set(OTHER_URL);
		served.holdVolume = null;
		hold.release();
		await screenReady();
		await settle();
		expect(stemBanner()).toBeNull();
		expect(captureButton().disabled).toBe(false);
	});

	it('the reload after a retake does not close a window opened in the new volume', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		await openWindow('Par 1');
		const hold = deferred();
		served.holdRecords = hold.promise;
		await retakeOpen();
		await vi.waitFor(() => expect(served.heldRecordReads).toBeGreaterThan(0));
		served.holdRecords = null;
		current.set(OTHER_URL);
		await screenReady();
		await openWindow('Par 5');
		hold.release();
		await settle();
		expect(windowText()).toContain('Par 5');
		expect(windowButton(en.lvm_retake)).toBeTruthy();
	});

	it("the guide's reads after a retake neither pause nor close anything in the new volume", async () => {
		served.records = [
			rec(41, 1, 9, 'rejected'),
			rec(43, 2, 9, 'rejected'),
			rec(51, 5, 10),
			rec(53, 6, 10)
		];
		served.pending = [41, 43];
		current.url = `${BASE_URL}&recordId=41`;
		serve();
		render(LivePreview);
		await vi.waitFor(() => expect(windowButton(en.lvm_retake)).toBeTruthy());
		expect(windowText()).toContain('Par 1');
		const hold = deferred();
		served.holdSummary = hold.promise;
		await retakeOpen();
		await vi.waitFor(() => expect(served.heldSummaryReads).toBeGreaterThan(0));
		served.holdSummary = null;
		// The summary read after the retake fails, once the screen is on volume 10.
		served.failSummary = true;
		current.set(OTHER_URL);
		await screenReady();
		await openWindow('Par 5');
		hold.release();
		await settle();
		expect(pausedPanel()).toBeNull();
		expect(windowText()).toContain('Par 5');
		expect(windowButton(en.lvm_retake)).toBeTruthy();
	});
});
