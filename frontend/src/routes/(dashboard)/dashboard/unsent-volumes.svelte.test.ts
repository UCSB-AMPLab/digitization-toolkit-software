// "Needs attention" on the Overview: the volumes with new records not sent
// to review (NEH-457), from GET /collections/to-send. Shown to the roles
// that send to review, with a row per volume; hidden when no volume is
// listed and for a reviewer, for whom nothing is requested. Each row sends
// its volume through the volume page's own confirmation (HandoverControls).
// After every answer to a send the list and the In progress counts are read
// again: the row leaves when nothing is left to send in its volume, the
// entry when no row is left, and the result (which volume's records were
// sent, or the volume page's refusal message) stays on a line of its own.
//
// Version: 0.4.1
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { render } from 'vitest-browser-svelte';
import { page } from 'vitest/browser';

vi.mock('$app/navigation', () => ({ goto: vi.fn() }));
vi.mock('$env/dynamic/public', () => ({ env: {} }));

import { authStore } from '$lib/stores/auth';
import { locale } from '$lib/i18n';
import { es } from '$lib/i18n/es';
import { en } from '$lib/i18n/en';
import { resetUnit } from '$lib/unit-mode';
import { activityApi, ApiError, collectionsApi, type VolumeToSend } from '$lib/api';
import { resetCameraKind } from '$lib/camera-kind';
import '../../../app.css';
import Overview from './+page.svelte';
import { hideProjects, serveOverview, signIn } from './overview-fixtures';

const TO_SEND: VolumeToSend[] = [
	{
		collectionId: 41,
		projectId: 1,
		name: 'Notaría segunda, tomo 41',
		filenameStem: 'co-ej-not-t041',
		toSend: 348
	},
	{
		collectionId: 9,
		projectId: 1,
		name: 'Juzgado civil, legajo 9',
		filenameStem: 'co-ej-juz-l009',
		toSend: 1
	}
];

const entry = () => page.getByRole('region', { name: es.dash_unsent_title(2) });

// The list as the backend gives it after the sends so far: a volume sent leaves it.
const servedAfterSends = (promote: { mock: { calls: unknown[][] } }) => async () =>
	TO_SEND.filter((v) => !promote.mock.calls.some(([id]) => id === v.collectionId));

const resultLine = (role: 'status' | 'alert') =>
	document.querySelector<HTMLElement>(`[data-unsent-result] [role="${role}"]`);

beforeEach(async () => {
	localStorage.clear();
	locale.set('es');
	await hideProjects();
});
afterEach(() => {
	vi.restoreAllMocks();
	authStore.clearSession();
	resetUnit();
	resetCameraKind();
	locale.set('es');
});

describe('Volumes with records to send', () => {
	for (const role of ['operator', 'admin'] as const) {
		it(`${role}: one row per volume, with its name, stem, count and a send button`, async () => {
			signIn(role);
			serveOverview('ok', { toSend: TO_SEND });
			render(Overview);
			const region = entry();
			await expect.element(region).toBeVisible();
			await expect.element(region.getByText(es.dash_unsent_body)).toBeVisible();
			const list = region.getByRole('region', { name: es.dash_unsent_list_title });
			const rows = list.getByRole('listitem');
			await expect.poll(() => rows.all().length).toBe(2);
			const first = rows.nth(0);
			await expect.element(first.getByText('Notaría segunda, tomo 41')).toBeVisible();
			await expect.element(first.getByText('co-ej-not-t041')).toBeVisible();
			await expect.element(first.getByText('348 registros nuevos')).toBeVisible();
			await expect
				.element(
					first.getByRole('button', {
						name: 'Enviar a revisión los registros nuevos de Notaría segunda, tomo 41'
					})
				)
				.toHaveTextContent('Enviar');
			await expect.element(rows.nth(1).getByText('1 registro nuevo')).toBeVisible();
		});
	}

	it('says the approved texts in English, singular and plural', () => {
		expect(en.dash_unsent_title(1)).toBe('1 volume has records that have not been sent to review');
		expect(en.dash_unsent_title(42)).toBe(
			'42 volumes have records that have not been sent to review'
		);
		expect(en.dash_unsent_body).toBe(
			'These records are captured, but nobody can review them until you send them to review.'
		);
		expect(en.dash_unsent_list_title).toBe('Volumes with records to send');
		expect(en.dash_unsent_count(1)).toBe('1 new record');
		expect(en.dash_unsent_count(12345)).toBe('12,345 new records');
		expect(en.dash_unsent_send_label('Tomo 4')).toBe('Send the new records of Tomo 4 to review');
		expect(es.dash_unsent_title(1)).toBe(
			'1 volumen tiene registros que no se han enviado a revisión'
		);
		expect(es.dash_unsent_title(42)).toBe(
			'42 volúmenes tienen registros que no se han enviado a revisión'
		);
		expect(es.dash_unsent_body).toBe(
			'Estos registros ya están capturados, pero nadie puede revisarlos hasta que los envíes a revisión.'
		);
		expect(es.dash_unsent_list_title).toBe('Volúmenes con registros por enviar');
		expect(es.dash_unsent_count(1)).toBe('1 registro nuevo');
		expect(es.dash_unsent_count(12345)).toBe('12.345 registros nuevos');
		expect(es.dash_unsent_send_label('Tomo 4')).toBe(
			'Enviar a revisión los registros nuevos de Tomo 4'
		);
	});

	it('is not drawn when no volume is listed', async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: [] });
		render(Overview);
		await expect.poll(() => served.toSend.mock.calls.length).toBe(1);
		await expect.poll(() => served.toSend.mock.settledResults.length).toBe(1);
		expect(document.querySelector('[data-unsent-volumes]')).toBeNull();
	});

	it('is neither requested nor drawn for a reviewer', async () => {
		signIn('reviewer');
		const served = serveOverview('ok', { toSend: TO_SEND });
		render(Overview);
		await expect.poll(() => document.querySelector('.subtitle')?.textContent).toBeTruthy();
		await expect.poll(() => vi.mocked(collectionsApi.listAll).mock.calls.length).toBe(1);
		expect(served.toSend).not.toHaveBeenCalled();
		expect(document.querySelector('[data-unsent-volumes]')).toBeNull();
	});

	it('sends through the confirmation; the row leaves, and the entry with the last row', async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: TO_SEND });
		const promote = vi
			.spyOn(collectionsApi, 'promote')
			.mockImplementation(async (id) => ({ collection_id: id, promoted: id === 41 ? 348 : 1 }));
		served.toSend.mockImplementation(servedAfterSends(promote));
		render(Overview);
		const rows = entry().getByRole('listitem');
		await expect.poll(() => rows.all().length).toBe(2);

		await rows
			.nth(0)
			.getByRole('button', { name: es.dash_unsent_send_label('Notaría segunda, tomo 41') })
			.click();
		const dialog = page.getByRole('dialog', { name: es.col_handover_confirm_title });
		await expect.element(dialog).toBeVisible();
		await expect.element(dialog.getByText(es.col_handover_confirm_body(348))).toBeVisible();
		expect(promote).not.toHaveBeenCalled();
		await dialog.getByRole('button', { name: es.col_handover_confirm_submit }).click();

		await expect.poll(() => promote.mock.calls).toEqual([[41]]);
		const one = page.getByRole('region', { name: es.dash_unsent_title(1) });
		await expect.element(one).toBeVisible();
		await expect.poll(() => one.getByRole('listitem').all().length).toBe(1);
		await expect.element(one.getByText('Juzgado civil, legajo 9')).toBeVisible();
		// Focus goes to the row now in the sent row's place.
		await expect
			.element(
				one.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			)
			.toHaveFocus();

		await one
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		await expect.poll(() => promote.mock.calls).toEqual([[41], [9]]);
		await expect.poll(() => document.querySelector('[data-unsent-volumes]')).toBeNull();
	});

	it("says which volume's records were sent, on a line that stays after the row and the block leave", async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: TO_SEND });
		const promote = vi
			.spyOn(collectionsApi, 'promote')
			.mockImplementation(async (id) => ({ collection_id: id, promoted: id === 41 ? 348 : 1 }));
		served.toSend.mockImplementation(servedAfterSends(promote));
		render(Overview);
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);

		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Notaría segunda, tomo 41') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		await expect
			.poll(() => resultLine('status')?.textContent)
			.toBe(es.dash_unsent_sent('Notaría segunda, tomo 41', 348));
		// The line is outside the rows.
		expect(resultLine('status')?.closest('[data-unsent-volumes]')).toBeNull();

		// The last row: the block leaves, the line stays and takes focus.
		await page
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		await expect.poll(() => document.querySelector('[data-unsent-volumes]')).toBeNull();
		await expect
			.poll(() => resultLine('status')?.textContent)
			.toBe(es.dash_unsent_sent('Juzgado civil, legajo 9', 1));
		await expect.poll(() => document.activeElement === resultLine('status')).toBe(true);
		expect(en.dash_unsent_sent('Tomo 4', 1)).toBe('1 record of Tomo 4 was sent to review.');
		expect(en.dash_unsent_sent('Tomo 4', 1200)).toBe(
			'1,200 records of Tomo 4 were sent to review.'
		);
		expect(es.dash_unsent_sent('Tomo 4', 1)).toBe('Se envió a revisión 1 registro de Tomo 4.');
		expect(es.dash_unsent_sent('Tomo 4', 12345)).toBe(
			'Se enviaron a revisión 12.345 registros de Tomo 4.'
		);
	});

	it('reads the list and the In progress counts again after a send', async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: TO_SEND });
		vi.spyOn(collectionsApi, 'promote').mockResolvedValue({ collection_id: 41, promoted: 2 });
		render(Overview);
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);
		await expect.poll(() => vi.mocked(activityApi.collections).mock.calls.length).toBe(1);
		// The backend sent 2 and 5 are left to send, captured since the list was read.
		served.toSend.mockResolvedValue([{ ...TO_SEND[0], toSend: 5 }, TO_SEND[1]]);

		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Notaría segunda, tomo 41') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();

		await expect.poll(() => served.toSend.mock.calls.length).toBe(2);
		await expect.poll(() => vi.mocked(activityApi.collections).mock.calls.length).toBe(2);
		await expect.element(entry().getByText('5 registros nuevos')).toBeVisible();
		await expect
			.poll(() => resultLine('status')?.textContent)
			.toBe(es.dash_unsent_sent('Notaría segunda, tomo 41', 2));
	});

	it('reads the list again after a refusal; the message stays when the row leaves', async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: TO_SEND });
		vi.spyOn(collectionsApi, 'promote').mockRejectedValue(
			new ApiError(
				'refused',
				{ code: 'recaptures_pending', pending: 3, message: 'retakes left' },
				409
			)
		);
		render(Overview);
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);
		// A retake is now pending in legajo 9, so the backend no longer lists it.
		served.toSend.mockResolvedValue([TO_SEND[0]]);

		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();

		await expect.poll(() => served.toSend.mock.calls.length).toBe(2);
		const one = page.getByRole('region', { name: es.dash_unsent_title(1) });
		await expect.poll(() => one.getByRole('listitem').all().length).toBe(1);
		await expect.poll(() => resultLine('alert')?.textContent).toBe(es.err_recaptures_pending(3));
		await expect
			.element(
				one.getByRole('button', { name: es.dash_unsent_send_label('Notaría segunda, tomo 41') })
			)
			.toHaveFocus();
	});

	it('disables every row while a send waits for its re-read, then focuses the row in its place', async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: TO_SEND });
		vi.spyOn(collectionsApi, 'promote').mockResolvedValue({ collection_id: 41, promoted: 348 });
		render(Overview);
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);
		let answer: (list: VolumeToSend[]) => void = () => {};
		served.toSend.mockImplementation(
			() => new Promise<VolumeToSend[]>((resolve) => (answer = resolve))
		);

		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Notaría segunda, tomo 41') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		await expect.poll(() => served.toSend.mock.calls.length).toBe(2);
		const other = entry().getByRole('button', {
			name: es.dash_unsent_send_label('Juzgado civil, legajo 9')
		});
		await expect.element(other).toBeDisabled();

		answer([TO_SEND[1]]);
		const one = page.getByRole('region', { name: es.dash_unsent_title(1) });
		const left = one.getByRole('button', {
			name: es.dash_unsent_send_label('Juzgado civil, legajo 9')
		});
		await expect.element(left).toBeEnabled();
		await expect.element(left).toHaveFocus();
		await expect
			.poll(() => resultLine('status')?.textContent)
			.toBe(es.dash_unsent_sent('Notaría segunda, tomo 41', 348));
	});

	it('cancelling the confirmation sends nothing and keeps the row', async () => {
		signIn('operator');
		serveOverview('ok', { toSend: TO_SEND });
		const promote = vi.spyOn(collectionsApi, 'promote');
		render(Overview);
		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.common_cancel })
			.click();
		await expect.element(page.getByRole('dialog')).not.toBeInTheDocument();
		expect(promote).not.toHaveBeenCalled();
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);
	});

	it('a refusal over records that cannot go shows the volume page refusal and keeps the row', async () => {
		signIn('operator');
		serveOverview('ok', { toSend: TO_SEND });
		vi.spyOn(collectionsApi, 'promote').mockRejectedValue(
			new ApiError('refused', { message: 'Cannot hand over', blocking_record_ids: [77] }, 422)
		);
		render(Overview);
		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		const refused = page.getByRole('dialog', { name: es.col_handover_refused_title });
		await expect.element(refused).toBeVisible();
		await expect.element(refused.getByText(es.col_handover_refused_body(1))).toBeVisible();
		await expect.element(refused.getByText(es.record_fallback_title(77))).toBeVisible();
		await expect.element(refused.getByText(es.col_handover_refused_unchanged)).toBeVisible();
		await refused.getByRole('button', { name: es.common_close }).click();
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);
	});

	it('a refusal over records that cannot go replaces the previous result on the line', async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: TO_SEND });
		const promote = vi.spyOn(collectionsApi, 'promote').mockImplementation(async (id) => {
			if (id === 9) {
				throw new ApiError(
					'refused',
					{ message: 'Cannot hand over', blocking_record_ids: [77] },
					422
				);
			}
			return { collection_id: id, promoted: 348 };
		});
		served.toSend.mockImplementation(async () =>
			TO_SEND.filter(
				(v) => !(v.collectionId === 41 && promote.mock.calls.some(([id]) => id === 41))
			)
		);
		render(Overview);
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);

		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Notaría segunda, tomo 41') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		await expect
			.poll(() => resultLine('status')?.textContent)
			.toBe(es.dash_unsent_sent('Notaría segunda, tomo 41', 348));

		await page
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		const refused = page.getByRole('dialog', { name: es.col_handover_refused_title });
		await expect.element(refused).toBeVisible();
		await refused.getByRole('button', { name: es.common_close }).click();
		await expect.poll(() => resultLine('alert')?.textContent).toBe(es.col_handover_refused_body(1));
		expect(resultLine('status')?.textContent).toBe('');
	});

	it('a refusal over records that cannot go stays on the line when the re-read drops the row', async () => {
		signIn('operator');
		const served = serveOverview('ok', { toSend: TO_SEND });
		vi.spyOn(collectionsApi, 'promote').mockRejectedValue(
			new ApiError('refused', { message: 'Cannot hand over', blocking_record_ids: [77] }, 422)
		);
		render(Overview);
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);
		// Meanwhile legajo 9's records were sent from its own page, so the list no longer holds it.
		served.toSend.mockResolvedValue([TO_SEND[0]]);

		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();

		const one = page.getByRole('region', { name: es.dash_unsent_title(1) });
		await expect.poll(() => one.getByRole('listitem').all().length).toBe(1);
		await expect.poll(() => resultLine('alert')?.textContent).toBe(es.col_handover_refused_body(1));
		await expect.element(page.getByRole('dialog')).not.toBeInTheDocument();
		await expect
			.element(
				one.getByRole('button', { name: es.dash_unsent_send_label('Notaría segunda, tomo 41') })
			)
			.toHaveFocus();
	});

	it('a refusal over retakes left shows the volume page message', async () => {
		signIn('operator');
		serveOverview('ok', { toSend: TO_SEND });
		vi.spyOn(collectionsApi, 'promote').mockRejectedValue(
			new ApiError(
				'refused',
				{ code: 'recaptures_pending', pending: 3, message: 'retakes left' },
				409
			)
		);
		render(Overview);
		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		await expect.element(page.getByRole('alert')).toHaveTextContent(es.err_recaptures_pending(3));
	});

	it('a failed send shows the volume page message', async () => {
		signIn('operator');
		serveOverview('ok', { toSend: TO_SEND });
		vi.spyOn(collectionsApi, 'promote').mockRejectedValue(new Error('network'));
		render(Overview);
		await entry()
			.getByRole('button', { name: es.dash_unsent_send_label('Juzgado civil, legajo 9') })
			.click();
		await page
			.getByRole('dialog', { name: es.col_handover_confirm_title })
			.getByRole('button', { name: es.col_handover_confirm_submit })
			.click();
		await expect.element(page.getByRole('alert')).toHaveTextContent(es.col_handover_send_error);
		await expect.poll(() => entry().getByRole('listitem').all().length).toBe(2);
	});

	it('lists 42 volumes, every one of them, as the retake list lists its volumes', async () => {
		signIn('operator');
		const many = Array.from({ length: 42 }, (_, i) => ({
			collectionId: 100 + i,
			projectId: 1,
			name: `Tomo ${100 + i}`,
			filenameStem: `co-ej-t${100 + i}`,
			toSend: 42 - i
		}));
		serveOverview('ok', { toSend: many });
		render(Overview);
		const region = page.getByRole('region', { name: es.dash_unsent_title(42) });
		await expect.element(region).toBeVisible();
		await expect.poll(() => region.getByRole('listitem').all().length).toBe(42);
	});
});
