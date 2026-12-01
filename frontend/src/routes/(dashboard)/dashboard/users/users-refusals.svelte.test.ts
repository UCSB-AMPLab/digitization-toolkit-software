// The Users page says why the backend refused a change, in the interface's
// language, and offers no action the backend refuses (NEH-451): a failed
// deletion is shown in the delete dialog; the administrator's own row offers
// no Delete, and the edit dialog for one's own account shows the role and
// the status as they are, disabled, with a line saying that another
// administrator makes these changes; the refusals of the edit and create
// forms are mapped from `detail.code`, or from the field a 422 names, with a
// generic fallback, never the backend's English text or a JSON dump.
//
// Version: 0.4.0
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { render } from 'vitest-browser-svelte';
import { page, userEvent } from 'vitest/browser';

vi.mock('$app/navigation', () => ({ goto: vi.fn() }));
vi.mock('$env/dynamic/public', () => ({ env: {} }));

import { authStore } from '$lib/stores/auth';
import { locale, type Locale } from '$lib/i18n';
import { en } from '$lib/i18n/en';
import { es } from '$lib/i18n/es';
import '../../../../app.css';
import UsersPage from './+page.svelte';

const users = [
	{
		id: 3,
		username: 'jefa',
		email: null,
		role: 'admin',
		is_active: true,
		created_at: '2026-01-01T00:00:00Z'
	},
	{
		id: 4,
		username: 'ana',
		email: null,
		role: 'operator',
		is_active: true,
		created_at: '2026-01-01T00:00:00Z'
	}
];

function json(body: unknown, status = 200) {
	return new Response(JSON.stringify(body), {
		status,
		headers: { 'Content-Type': 'application/json' }
	});
}

let answer: (method: string, path: string) => Response | null;

beforeEach(() => {
	locale.set('en');
	answer = () => null;
	authStore.setSession({ id: 3, username: 'jefa', email: null, role: 'admin', is_active: true });
	vi.spyOn(globalThis, 'fetch').mockImplementation(async (input, init) => {
		const url = new URL(
			typeof input === 'string' ? input : (input as Request).url,
			'http://localhost:8000'
		);
		const method = (init?.method ?? 'GET').toUpperCase();
		const given = answer(method, url.pathname);
		if (given) return given;
		if (url.pathname === '/auth/users') return json(users);
		return json(null);
	});
});
afterEach(() => {
	vi.restoreAllMocks();
	authStore.clearSession();
});

const LOCALES: [Locale, typeof en][] = [
	['en', en],
	['es', es]
];

function rowOf(name: string) {
	return [...document.querySelectorAll('tr.table-row')].find((r) =>
		r.querySelector('.user-fullname')?.textContent?.trim() === name
	) as HTMLElement;
}

async function openMenu(name: string, msgs = en) {
	render(UsersPage);
	await expect.element(page.getByText(name, { exact: true })).toBeVisible();
	(rowOf(name).querySelector('.btn-actions') as HTMLElement).click();
	await expect.element(page.getByRole('button', { name: msgs.common_edit })).toBeInTheDocument();
}

// The dropdown is fixed to the row's button, which the narrow test frame
// leaves outside the viewport, so its items are clicked through the DOM.
async function clickItem(name: string) {
	const item = page.getByRole('button', { name });
	await expect.element(item).toBeInTheDocument();
	(item.element() as HTMLButtonElement).click();
	await expect.element(page.getByRole('dialog')).toBeVisible();
}

function dialog(): HTMLElement {
	return document.querySelector('[role="dialog"]') as HTMLElement;
}

describe('a failed deletion', () => {
	for (const [lang, msgs] of LOCALES) {
		it(`is shown in the dialog, which stays open (${lang})`, async () => {
			locale.set(lang);
			answer = (method) =>
				method === 'DELETE'
					? json(
							{
								detail: {
									code: 'last_active_admin',
									message: 'Cannot delete the last active admin'
								}
							},
							400
						)
					: null;
			render(UsersPage);
			await expect.element(page.getByText('ana', { exact: true })).toBeVisible();
			(rowOf('ana').querySelector('.btn-actions') as HTMLElement).click();
			await clickItem(msgs.common_delete);
			await page.getByRole('button', { name: msgs.users_delete_btn }).click();
			await expect.element(page.getByText(msgs.users_err_last_admin)).toBeVisible();
			expect(dialog().textContent).toContain(msgs.users_err_last_admin);
		});
	}

	it('gets the generic line for a refusal without a known code', async () => {
		answer = (method) => (method === 'DELETE' ? json({ detail: 'Internal error' }, 500) : null);
		render(UsersPage);
		await expect.element(page.getByText('ana', { exact: true })).toBeVisible();
		(rowOf('ana').querySelector('.btn-actions') as HTMLElement).click();
		await clickItem(en.common_delete);
		await page.getByRole('button', { name: en.users_delete_btn }).click();
		await expect.element(page.getByText(en.users_err_delete)).toBeVisible();
		expect(dialog().textContent).not.toContain('Internal error');
	});
});

describe("the administrator's own row", () => {
	it('offers Edit but not Delete', async () => {
		await openMenu('jefa');
		await expect.element(page.getByRole('button', { name: en.common_delete })).not.toBeInTheDocument();
	});

	it("offers Delete on another person's row", async () => {
		await openMenu('ana');
		await expect.element(page.getByRole('button', { name: en.common_delete })).toBeInTheDocument();
	});

	for (const [lang, msgs] of LOCALES) {
		it(`shows the role and status disabled, and says who changes them (${lang})`, async () => {
			locale.set(lang);
			await openMenu('jefa', msgs);
			await clickItem(msgs.common_edit);
			await expect.element(page.getByText(msgs.users_own_account_note)).toBeVisible();
			const d = dialog();
			const roleButtons = [...d.querySelectorAll('button.role-option')] as HTMLButtonElement[];
			expect(roleButtons.length).toBe(3);
			expect(roleButtons.every((b) => b.disabled)).toBe(true);
			expect((d.querySelector('button.active-toggle') as HTMLButtonElement).disabled).toBe(true);
		});
	}

	it("leaves the role and status of another person's account enabled, with no such line", async () => {
		await openMenu('ana');
		await clickItem(en.common_edit);
		await expect.element(page.getByRole('dialog')).toBeVisible();
		const d = dialog();
		expect(d.textContent).not.toContain(en.users_own_account_note);
		const roleButtons = [...d.querySelectorAll('button.role-option')] as HTMLButtonElement[];
		expect(roleButtons.some((b) => b.disabled)).toBe(false);
		expect((d.querySelector('button.active-toggle') as HTMLButtonElement).disabled).toBe(false);
	});
});

describe('refusals of the edit form', () => {
	async function saveRoleOfAna(response: Response, msgs = en) {
		answer = (method, path) => (method === 'PATCH' && path.endsWith('/role') ? response : null);
		await openMenu('ana', msgs);
		await clickItem(msgs.common_edit);
		await page.getByRole('button', { name: new RegExp(msgs.role_reviewer) }).click();
		await page.getByRole('button', { name: msgs.common_save_changes }).click();
	}

	for (const [lang, msgs] of LOCALES) {
		it(`shows the testing account's refusal in the interface's words (${lang})`, async () => {
			locale.set(lang);
			await saveRoleOfAna(
				json({ detail: { code: 'testing_account', message: 'This is the testing account.' } }, 409),
				msgs
			);
			await expect.element(page.getByText(msgs.users_err_testing_account)).toBeVisible();
		});
	}

	it("shows one's own role change refused in the interface's words", async () => {
		await saveRoleOfAna(
			json(
				{ detail: { code: 'own_role_change', message: 'Admins cannot change their own role' } },
				400
			)
		);
		await expect.element(page.getByText(en.users_err_own_role)).toBeVisible();
		expect(dialog().textContent).not.toContain('Admins cannot');
	});

	it('gets the generic line for a refusal without a known code', async () => {
		await saveRoleOfAna(json({ detail: 'Something else' }, 400));
		await expect.element(page.getByText(en.users_err_save)).toBeVisible();
		expect(dialog().textContent).not.toContain('Something else');
	});
});

describe('refusals of the create form', () => {
	async function create(response: Response, msgs = en) {
		answer = (method, path) => (method === 'POST' && path === '/auth/register' ? response : null);
		render(UsersPage);
		await expect.element(page.getByText('jefa', { exact: true })).toBeVisible();
		await page.getByRole('button', { name: msgs.users_new }).click();
		await userEvent.fill(page.getByPlaceholder(msgs.users_ph_username), 'nueva');
		await userEvent.fill(page.getByPlaceholder(msgs.users_ph_password), 'fake-pw-12');
		await userEvent.fill(page.getByPlaceholder(msgs.users_ph_confirm), 'fake-pw-12');
		await page.getByRole('button', { name: msgs.users_create_btn }).click();
	}

	for (const [lang, msgs] of LOCALES) {
		it(`says that the username or email exists (${lang})`, async () => {
			locale.set(lang);
			await create(
				json(
					{
						detail: {
							code: 'username_or_email_exists',
							message: 'Username or email already exists'
						}
					},
					409
				),
				msgs
			);
			await expect.element(page.getByText(msgs.users_err_exists)).toBeVisible();
		});
	}

	it('reads a 422 on the email as an email format refusal, not as JSON', async () => {
		await create(
			json(
				{
					detail: [
						{
							type: 'value_error',
							loc: ['body', 'email'],
							msg: 'Value error, Invalid email format'
						}
					]
				},
				422
			)
		);
		await expect.element(page.getByText(en.users_val_email_format)).toBeVisible();
		expect(dialog().textContent).not.toContain('value_error');
	});

	it('reads a 422 on the password as a password Captua did not accept', async () => {
		await create(
			json(
				{ detail: { code: 'password_invalid', message: 'The password holds characters.' } },
				422
			)
		);
		await expect.element(page.getByText(en.users_password_err_invalid)).toBeVisible();
	});

	it('gets the generic line for an unknown 422', async () => {
		await create(
			json({ detail: [{ type: 'missing', loc: ['body', 'username'], msg: 'Field required' }] }, 422)
		);
		await expect.element(page.getByText(en.users_err_create)).toBeVisible();
		expect(dialog().textContent).not.toContain('Field required');
	});
});
