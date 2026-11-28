// The capture screen's answer to a capture refused because a lens reads AF
// (NEH-335). The backend answers 409 `lens_on_af` with the cameras that read
// AF. Every path that captures (the capture button, "Retake the last
// opening", a retake from the image window and "Capture another here")
// opens one dialog that names the camera and offers "Capture anyway" and
// "Cancel". "Capture anyway" sends the same capture again with
// `allow_lens_af` and a fresh client_capture_id; "Cancel" sends nothing more
// and shows the refusal's message where the path shows its errors. Every
// request is answered by a fetch mock keyed on the path, as in
// capture-refusals-page.svelte.test.ts.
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

type Img = {
	id: number;
	record_id: number;
	filename: string;
	file_path: string;
	format: string;
	role: string;
	is_current: boolean;
};
type Rec = {
	id: number;
	title: string;
	status: string;
	sequence: number;
	capture_mode: string;
	collection_id: number;
	images: Img[];
	missing_side: string | null;
	missing_expected: string | null;
	missing_note: string | null;
	missing_request_id: string | null;
	closed_reason: string | null;
	closed_note: string | null;
};

function img(id: number, recordId: number, role: string): Img {
	return {
		id,
		record_id: recordId,
		filename: `${id}.jpg`,
		file_path: `/${id}`,
		format: 'jpg',
		role,
		is_current: true
	};
}

function rec(id: number, sequence: number, mode: 'dual' | 'single'): Rec {
	return {
		id,
		title: `Par ${sequence}`,
		status: 'captured',
		sequence,
		capture_mode: mode,
		collection_id: 9,
		images:
			mode === 'dual'
				? [img(id * 10, id, 'left'), img(id * 10 + 1, id, 'right')]
				: [img(id * 10, id, 'single')],
		missing_side: null,
		missing_expected: null,
		missing_note: null,
		missing_request_id: null,
		closed_reason: null,
		closed_note: null
	};
}

function placeholder(id: number, sequence: number): Rec {
	return {
		...rec(id, sequence, 'dual'),
		images: [],
		missing_side: 'both',
		missing_expected: 'Folios 90v y 91r',
		missing_note: null
	};
}

const NOT_NEEDED = { needs_setup: false, reasons: [], confirmed_pair: { left: 'a', right: 'b' } };
const SETUP_NEEDED = {
	needs_setup: true,
	reasons: [{ code: 'role_unconfirmed', message: 'English', hardware_ids: ['b'] }],
	confirmed_pair: null
};
const CARD_DONE = { enabled: true, needed: false, reason: null, status: 'present', sets: [] };
const CARD_PENDING = { enabled: true, needed: true, reason: 'start', status: 'none', sets: [] };
const OPEN_SET = {
	id: 5,
	number: 1,
	outcome: null,
	capture_mode: 'dual',
	cameras: [{ camera_index: 0 }, { camera_index: 1 }],
	shots: []
};

// The two refusals, as app/api/cameras.py and app/core/colour_card.py send them.
const REFUSALS = {
	setup: {
		code: 'camera_setup_needed',
		message:
			"The cameras' pages are not set. Confirm which page each camera photographs, then capture.",
		reasons: ['role_unconfirmed']
	},
	unreadable: {
		code: 'camera_setup_needed',
		message:
			'Captua could not read the camera list to check which page each camera photographs. Reload the camera list, then capture.',
		reasons: ['camera_list_unreadable']
	},
	card: {
		code: 'colour_card_pending',
		message: 'English',
		reason: 'start'
	}
};

const served = {
	records: [] as Rec[],
	captures: [] as { path: string; body: Record<string, unknown> }[],
	nextId: 600,
	// The next capture is refused with this detail.
	failNext: null as null | Record<string, unknown>,
	// While true, every capture is refused with failNext, not only the next.
	refuseAll: false,
	setup: NOT_NEEDED as Record<string, unknown>,
	setupReads: 0,
	card: CARD_DONE as Record<string, unknown>,
	cardReads: 0,
	// While set, a read of a volume waits for it (the stem read again after a 409).
	holdVolume: null as Promise<void> | null,
	heldVolumeReads: 0,
	// While set, the answer to a capture waits for it.
	holdCapture: null as Promise<void> | null
};

function deferred() {
	let release = () => {};
	const promise = new Promise<void>((resolve) => (release = resolve));
	return { promise, release };
}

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
		if (path.endsWith('/cameras/setup')) {
			served.setupReads++;
			return json(served.setup);
		}
		if (path.endsWith('/cameras/roles') && method === 'PUT')
			return json({ devices: [], setup: NOT_NEEDED });
		if (path.endsWith('/colour-card/sets') && method === 'POST') return json(OPEN_SET);
		if (path.endsWith('/colour-card/skip') && method === 'POST')
			return json({ ...OPEN_SET, outcome: 'skipped' });
		if (path.endsWith('/colour-card') && method === 'GET') {
			served.cardReads++;
			return json(served.card);
		}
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
		if (path.endsWith('/records/to-retake/summary'))
			return json({ pendingRecords: 0, volumes: [], turn: { state: 'free', unlockedBy: null } });
		if (path.endsWith('/imports/digitisation-lists')) return json([]);
		if (/\/records\/\d+\/rejections$/.test(path)) return json([]);
		const volume = path.match(/\/collections\/(\d+)$/);
		if (volume && served.holdVolume) {
			served.heldVolumeReads++;
			await served.holdVolume;
		}
		if (volume)
			return json({
				id: Number(volume[1]),
				name: 'Tomo 17',
				project_id: 2,
				created_at: '2026-01-01T00:00:00',
				filename_stem: 'co-ahr-not-t017',
				custom_attributes: null
			});
		if (path.endsWith('/projects/2')) return json({ id: 2, name: 'AHR' });
		if (path.endsWith('/records/')) return json(served.records);
		if (path.endsWith('/cameras/capture') || path.endsWith('/cameras/capture/dual')) {
			const body = JSON.parse(String(init?.body ?? '{}')) as Record<string, unknown>;
			served.captures.push({ path, body });
			if (served.holdCapture) await served.holdCapture;
			if (served.failNext !== null) {
				const detail = served.failNext;
				if (!served.refuseAll) served.failNext = null;
				return json({ detail }, 409);
			}
			const mode = path.endsWith('/dual') ? 'dual' : 'single';
			if (typeof body.record_id === 'number') {
				const target = served.records.find((r) => r.id === body.record_id)!;
				const fresh = rec(target.id, target.sequence, mode);
				target.images = fresh.images.map((i) => ({ ...i, id: i.id + 1000 }));
				target.missing_side = null;
				return json({
					success: true,
					record_id: target.id,
					image_ids: target.images.map((i) => i.id)
				});
			}
			const id = served.nextId++;
			let seq = Math.max(0, ...served.records.map((r) => r.sequence)) + 1;
			let at = served.records.length;
			if (typeof body.afterRecordId === 'number') {
				at = served.records.findIndex((r) => r.id === body.afterRecordId) + 1;
				seq = served.records[at - 1].sequence + 1;
				for (const r of served.records) if (r.sequence >= seq) r.sequence++;
			}
			const added = rec(id, seq, mode);
			served.records.splice(at, 0, added);
			return json({ success: true, record_id: id, image_ids: added.images.map((i) => i.id) });
		}
		return json([]);
	});
}

beforeEach(() => {
	locale.set('en');
	current.url = BASE_URL;
	served.records = [rec(41, 95, 'dual'), rec(43, 97, 'dual')];
	served.captures = [];
	served.nextId = 600;
	served.failNext = null;
	served.refuseAll = false;
	served.setup = NOT_NEEDED;
	served.setupReads = 0;
	served.card = CARD_DONE;
	served.cardReads = 0;
	served.holdVolume = null;
	served.heldVolumeReads = 0;
	served.holdCapture = null;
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

function words(el: Element): string {
	const copy = el.cloneNode(true) as HTMLElement;
	copy.querySelectorAll('.material-symbols-outlined').forEach((icon) => icon.remove());
	return copy.textContent?.trim() ?? '';
}
const buttonIn = (root: ParentNode | null, name: string) =>
	[...(root?.querySelectorAll('button') ?? [])].find(
		(b) => words(b) === name || b.getAttribute('aria-label') === name
	) as HTMLButtonElement | undefined;
const captureButton = () => document.querySelector('button.capture-btn') as HTMLButtonElement;
const banner = () => {
	const el = document.querySelector('.capture-error-banner');
	return el ? words(el) : '';
};
const whichStep = () => document.querySelector('[data-which-camera]') as HTMLElement | null;
const cardStep = () => document.querySelector('[data-colour-card]') as HTMLElement | null;
const dialogText = () => document.querySelector('[role="dialog"]')?.textContent ?? '';
const viewportArea = () => document.querySelector('.camera-viewport')?.parentElement ?? null;
const confirmBox = () => document.querySelector('.retake-last-confirm') as HTMLElement | null;
// Lets the screen act on an answer: enough for a read it would start to be sent.
const settle = () => new Promise((resolve) => setTimeout(resolve, 300));

async function screenReady() {
	await vi.waitFor(() => expect(captureButton()?.disabled).toBe(false));
}

const AF = (cameras: number[]) => ({ code: 'lens_on_af', message: 'English', cameras });
const afDialog = () => document.querySelector('[data-lens-af]') as HTMLElement | null;

async function captureAnyway() {
	await vi.waitFor(() => expect(buttonIn(afDialog(), en.lv_af_capture_anyway)).toBeTruthy());
	buttonIn(afDialog(), en.lv_af_capture_anyway)!.click();
}

async function cancelDialog() {
	await vi.waitFor(() => expect(buttonIn(afDialog(), en.common_cancel)).toBeTruthy());
	buttonIn(afDialog(), en.common_cancel)!.click();
	await vi.waitFor(() => expect(afDialog()).toBeNull());
}

function expectResent(first: number) {
	const a = served.captures[first].body;
	const b = served.captures[first + 1].body;
	expect(a.allow_lens_af ?? false).toBe(false);
	expect(b.allow_lens_af).toBe(true);
	expect(b.client_capture_id).not.toBe(a.client_capture_id);
	// The default record title is the time to the second, so a resend after
	// the dialog may carry a later one.
	const strip = (body: Record<string, unknown>) => {
		const { client_capture_id: _id, allow_lens_af: _af, record_title: _title, ...rest } = body;
		return rest;
	};
	expect(strip(b)).toEqual(strip(a));
	expect(served.captures[first + 1].path).toBe(served.captures[first].path);
}

describe('capture screen: a capture refused while a lens reads AF (NEH-335)', () => {
	it('the dialog names the camera; "Capture anyway" sends the capture again, allowed', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		served.failNext = AF([1]);
		captureButton().click();
		await vi.waitFor(() => expect(afDialog()).not.toBeNull());
		expect(words(afDialog()!)).toContain(en.lv_af_title(false));
		expect(words(afDialog()!)).toContain(en.lv_af_body('right'));
		expect(words(afDialog()!)).toContain(en.lv_af_fix(false));
		expect(document.body.textContent).not.toContain('English');
		await captureAnyway();
		await vi.waitFor(() => expect(served.captures).toHaveLength(2));
		expectResent(0);
		await vi.waitFor(() => expect(afDialog()).toBeNull());
		await settle();
		expect(banner()).toBe('');
		expect(served.captures).toHaveLength(2);
	});

	it('both cameras on AF: the dialog says both', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		served.failNext = AF([0, 1]);
		captureButton().click();
		await vi.waitFor(() => expect(afDialog()).not.toBeNull());
		expect(words(afDialog()!)).toContain(en.lv_af_title(true));
		expect(words(afDialog()!)).toContain(en.lv_af_body('both'));
		expect(words(afDialog()!)).toContain(en.lv_af_fix(true));
	});

	it('"Cancel" sends nothing more and shows the refusal in the banner', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		served.failNext = AF([0]);
		captureButton().click();
		await cancelDialog();
		await vi.waitFor(() => expect(banner()).toBe(en.lv_err_lens_af('left')));
		await settle();
		expect(served.captures).toHaveLength(1);
	});

	it('single-camera mode: the dialog says "the camera"', async () => {
		served.records = [rec(41, 95, 'single'), rec(43, 97, 'single')];
		serve();
		render(LivePreview);
		await screenReady();
		served.failNext = AF([0]);
		captureButton().click();
		await vi.waitFor(() => expect(afDialog()).not.toBeNull());
		expect(words(afDialog()!)).toContain(en.lv_af_body('single'));
		await captureAnyway();
		await vi.waitFor(() => expect(served.captures).toHaveLength(2));
		expect(served.captures[1].path.endsWith('/cameras/capture')).toBe(true);
		expectResent(0);
	});

	it('"Retake the last opening": "Capture anyway" retakes the same record, allowed', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		captureButton().click();
		await vi.waitFor(() => expect(served.captures).toHaveLength(1));
		await vi.waitFor(() =>
			expect(buttonIn(viewportArea(), en.lv_retake_last(false))?.disabled).toBe(false)
		);
		buttonIn(viewportArea(), en.lv_retake_last(false))!.click();
		await vi.waitFor(() => expect(confirmBox()).not.toBeNull());
		served.failNext = AF([1]);
		buttonIn(confirmBox(), en.common_confirm)!.click();
		await captureAnyway();
		await vi.waitFor(() => expect(served.captures).toHaveLength(3));
		expect(served.captures[1].body.record_id).toBe(600);
		expectResent(1);
		await settle();
		expect(banner()).toBe('');
	});

	it('"Retake the last opening" cancelled: the refusal in the banner', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		captureButton().click();
		await vi.waitFor(() => expect(served.captures).toHaveLength(1));
		await vi.waitFor(() =>
			expect(buttonIn(viewportArea(), en.lv_retake_last(false))?.disabled).toBe(false)
		);
		buttonIn(viewportArea(), en.lv_retake_last(false))!.click();
		await vi.waitFor(() => expect(confirmBox()).not.toBeNull());
		served.failNext = AF([0, 1]);
		buttonIn(confirmBox(), en.common_confirm)!.click();
		await cancelDialog();
		await vi.waitFor(() => expect(banner()).toBe(en.lv_err_lens_af('both')));
		expect(served.captures).toHaveLength(2);
	});

	it('a retake from the image window: "Capture anyway" retakes it, allowed', async () => {
		served.records = [rec(60, 1, 'single'), rec(50, 2, 'dual')];
		serve();
		render(LivePreview);
		await screenReady();
		const thumbOf = (title: string) =>
			[...document.querySelectorAll<HTMLButtonElement>('.thumbnail-item')].find((b) =>
				b.getAttribute('aria-label')?.includes(title)
			);
		const dialogButton = (name: string) =>
			[...document.querySelectorAll<HTMLButtonElement>('[role="dialog"] button')].find(
				(b) => b.textContent?.trim().endsWith(name) && !b.disabled
			);
		await vi.waitFor(() => expect(thumbOf('Par 1')?.disabled).toBe(false));
		thumbOf('Par 1')!.click();
		await vi.waitFor(() => expect(dialogButton(en.lvm_retake)).toBeTruthy());
		dialogButton(en.lvm_retake)!.click();
		await vi.waitFor(() => expect(dialogButton(en.common_confirm)).toBeTruthy());
		served.failNext = AF([0]);
		dialogButton(en.common_confirm)!.click();
		await vi.waitFor(() => expect(afDialog()).not.toBeNull());
		expect(words(afDialog()!)).toContain(en.lv_af_body('single'));
		await captureAnyway();
		await vi.waitFor(() => expect(served.captures).toHaveLength(2));
		expect(served.captures[1].body.record_id).toBe(60);
		expectResent(0);
	});

	it('a retake from the image window cancelled: the refusal in the window', async () => {
		served.records = [rec(60, 1, 'single'), rec(50, 2, 'dual')];
		serve();
		render(LivePreview);
		await screenReady();
		const thumbOf = (title: string) =>
			[...document.querySelectorAll<HTMLButtonElement>('.thumbnail-item')].find((b) =>
				b.getAttribute('aria-label')?.includes(title)
			);
		const dialogButton = (name: string) =>
			[...document.querySelectorAll<HTMLButtonElement>('[role="dialog"] button')].find(
				(b) => b.textContent?.trim().endsWith(name) && !b.disabled
			);
		await vi.waitFor(() => expect(thumbOf('Par 1')?.disabled).toBe(false));
		thumbOf('Par 1')!.click();
		await vi.waitFor(() => expect(dialogButton(en.lvm_retake)).toBeTruthy());
		dialogButton(en.lvm_retake)!.click();
		await vi.waitFor(() => expect(dialogButton(en.common_confirm)).toBeTruthy());
		served.failNext = AF([0]);
		dialogButton(en.common_confirm)!.click();
		await cancelDialog();
		await vi.waitFor(() => expect(dialogText()).toContain(en.lv_err_lens_af('single')));
		expect(served.captures).toHaveLength(1);
	});

	it('"Capture another here": "Capture anyway" inserts after the same record, allowed', async () => {
		current.url = `${BASE_URL}&recordId=42`;
		served.records = [rec(41, 95, 'dual'), placeholder(42, 96), rec(43, 97, 'dual')];
		serve();
		const screen = render(LivePreview);
		const dialog = screen.getByRole('dialog');
		await dialog.getByRole('button', { name: en.retakes_capture, exact: true }).click();
		await expect.element(dialog.getByText(en.cap_another_q(null))).toBeVisible();
		served.failNext = AF([1]);
		buttonIn(document.querySelector('[role="dialog"]'), en.cap_another)!.click();
		await captureAnyway();
		await vi.waitFor(() => expect(served.captures).toHaveLength(3));
		expect(served.captures[1].body.afterRecordId).toBe(42);
		expectResent(1);
	});

	it('"Capture another here" cancelled: the refusal in the panel', async () => {
		current.url = `${BASE_URL}&recordId=42`;
		served.records = [rec(41, 95, 'dual'), placeholder(42, 96), rec(43, 97, 'dual')];
		serve();
		const screen = render(LivePreview);
		const dialog = screen.getByRole('dialog');
		await dialog.getByRole('button', { name: en.retakes_capture, exact: true }).click();
		await expect.element(dialog.getByText(en.cap_another_q(null))).toBeVisible();
		served.failNext = AF([1]);
		buttonIn(document.querySelector('[role="dialog"]'), en.cap_another)!.click();
		await cancelDialog();
		await vi.waitFor(() => expect(dialogText()).toContain(en.lv_err_lens_af('right')));
		expect(served.captures).toHaveLength(2);
	});

	// Each dialog belongs to one capture attempt: leaving the volume answers
	// it "no", the gate is free again, nothing is sent again, and coming back
	// shows neither the dialog nor the refusal.
	const OTHER_URL = 'http://localhost/live-preview?projectId=2&collectionId=10';

	it("another volume, and back: the capture button's question is gone, and nothing is resent", async () => {
		serve();
		render(LivePreview);
		await screenReady();
		served.failNext = AF([1]);
		captureButton().click();
		await vi.waitFor(() => expect(afDialog()).not.toBeNull());
		current.set(OTHER_URL);
		await vi.waitFor(() => expect(afDialog()).toBeNull());
		await screenReady();
		current.set(BASE_URL);
		await screenReady();
		await settle();
		expect(afDialog()).toBeNull();
		expect(banner()).toBe('');
		expect(served.captures).toHaveLength(1);
		captureButton().click();
		await vi.waitFor(() => expect(served.captures).toHaveLength(2));
		expect(served.captures[1].body.allow_lens_af ?? false).toBe(false);
	});

	it("another volume, and back: a retake's question is gone, and nothing is resent", async () => {
		served.records = [rec(60, 1, 'single'), rec(50, 2, 'dual')];
		serve();
		render(LivePreview);
		await screenReady();
		const thumbOf = (title: string) =>
			[...document.querySelectorAll<HTMLButtonElement>('.thumbnail-item')].find((b) =>
				b.getAttribute('aria-label')?.includes(title)
			);
		const dialogButton = (name: string) =>
			[...document.querySelectorAll<HTMLButtonElement>('[role="dialog"] button')].find(
				(b) => b.textContent?.trim().endsWith(name) && !b.disabled
			);
		await vi.waitFor(() => expect(thumbOf('Par 1')?.disabled).toBe(false));
		thumbOf('Par 1')!.click();
		await vi.waitFor(() => expect(dialogButton(en.lvm_retake)).toBeTruthy());
		dialogButton(en.lvm_retake)!.click();
		await vi.waitFor(() => expect(dialogButton(en.common_confirm)).toBeTruthy());
		served.failNext = AF([0]);
		dialogButton(en.common_confirm)!.click();
		await vi.waitFor(() => expect(afDialog()).not.toBeNull());
		current.set(OTHER_URL);
		await vi.waitFor(() => expect(afDialog()).toBeNull());
		current.set(BASE_URL);
		await screenReady();
		await settle();
		expect(afDialog()).toBeNull();
		expect(banner()).toBe('');
		expect(document.body.textContent).not.toContain(en.lv_err_lens_af('single'));
		expect(served.captures).toHaveLength(1);
	});

	// The attempt is the visit's: a volume change before the dialog opens
	// (while the stem is read again after the 409, or while the request is
	// on its way) ends it silently, even after a return to the same volume.
	for (const back of [false, true]) {
		const route = back ? 'A, B and back to A' : 'A to B';
		it(`the capture button, ${route} while the stem is read again: no question, nothing resent`, async () => {
			serve();
			render(LivePreview);
			await screenReady();
			const hold = deferred();
			served.holdVolume = hold.promise;
			served.failNext = AF([1]);
			captureButton().click();
			await vi.waitFor(() => expect(served.heldVolumeReads).toBeGreaterThan(0));
			current.set(OTHER_URL);
			if (back) {
				await settle();
				current.set(BASE_URL);
			}
			served.holdVolume = null;
			hold.release();
			await screenReady();
			await settle();
			expect(afDialog()).toBeNull();
			expect(banner()).toBe('');
			expect(served.captures).toHaveLength(1);
		});

		it(`a retake from the image window, ${route} while it is sent: no question, nothing resent`, async () => {
			served.records = [rec(60, 1, 'single'), rec(50, 2, 'dual')];
			serve();
			render(LivePreview);
			await screenReady();
			const thumbOf = (title: string) =>
				[...document.querySelectorAll<HTMLButtonElement>('.thumbnail-item')].find((b) =>
					b.getAttribute('aria-label')?.includes(title)
				);
			const dialogButton = (name: string) =>
				[...document.querySelectorAll<HTMLButtonElement>('[role="dialog"] button')].find(
					(b) => b.textContent?.trim().endsWith(name) && !b.disabled
				);
			await vi.waitFor(() => expect(thumbOf('Par 1')?.disabled).toBe(false));
			thumbOf('Par 1')!.click();
			await vi.waitFor(() => expect(dialogButton(en.lvm_retake)).toBeTruthy());
			dialogButton(en.lvm_retake)!.click();
			await vi.waitFor(() => expect(dialogButton(en.common_confirm)).toBeTruthy());
			const hold = deferred();
			served.holdCapture = hold.promise;
			served.failNext = AF([0]);
			dialogButton(en.common_confirm)!.click();
			await vi.waitFor(() => expect(served.captures).toHaveLength(1));
			current.set(OTHER_URL);
			if (back) {
				await settle();
				current.set(BASE_URL);
			}
			served.holdCapture = null;
			hold.release();
			await screenReady();
			await settle();
			expect(afDialog()).toBeNull();
			expect(document.body.textContent).not.toContain(en.lv_err_lens_af('single'));
			expect(served.captures).toHaveLength(1);
		});
	}

	it('"Retake the last opening" cancelled, A, B and back to A while the stem is read again: no banner', async () => {
		serve();
		render(LivePreview);
		await screenReady();
		captureButton().click();
		await vi.waitFor(() => expect(served.captures).toHaveLength(1));
		await vi.waitFor(() =>
			expect(buttonIn(viewportArea(), en.lv_retake_last(false))?.disabled).toBe(false)
		);
		buttonIn(viewportArea(), en.lv_retake_last(false))!.click();
		await vi.waitFor(() => expect(confirmBox()).not.toBeNull());
		served.failNext = AF([1]);
		buttonIn(confirmBox(), en.common_confirm)!.click();
		await vi.waitFor(() => expect(afDialog()).not.toBeNull());
		const hold = deferred();
		served.holdVolume = hold.promise;
		await cancelDialog();
		await vi.waitFor(() => expect(served.heldVolumeReads).toBeGreaterThan(0));
		current.set(OTHER_URL);
		await settle();
		current.set(BASE_URL);
		served.holdVolume = null;
		hold.release();
		await screenReady();
		await settle();
		expect(banner()).toBe('');
		expect(afDialog()).toBeNull();
		expect(served.captures).toHaveLength(2);
	});
});
