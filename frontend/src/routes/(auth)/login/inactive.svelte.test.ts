// NEH-450: the right password of an account set to Inactive is answered 403
// with detail code `account_inactive`. The login page says that the account
// is deactivated and that an administrator can reactivate it, never that the
// server cannot be reached.
//
// Version: 0.4.0
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { render } from 'vitest-browser-svelte';

const gotoMock = vi.hoisted(() => vi.fn());
vi.mock('$app/navigation', () => ({ goto: gotoMock }));
vi.mock('$env/dynamic/public', () => ({ env: {} }));

import { authStore } from '$lib/stores/auth';
import { locale } from '$lib/i18n';
import { en } from '$lib/i18n/en';
import { es } from '$lib/i18n/es';
import LoginPage from './+page.svelte';

function respondToLogin() {
	vi.spyOn(globalThis, 'fetch').mockImplementation(async (input) => {
		const url = String(input);
		if (url.endsWith('/health')) {
			return new Response(JSON.stringify({ status: 'ok' }), {
				status: 200,
				headers: { 'Content-Type': 'application/json' }
			});
		}
		return new Response(
			JSON.stringify({ detail: { code: 'account_inactive', message: 'User is inactive' } }),
			{ status: 403, headers: { 'Content-Type': 'application/json' } }
		);
	});
}

beforeEach(() => {
	gotoMock.mockClear();
	authStore.clearSession();
});

afterEach(() => {
	vi.restoreAllMocks();
});

describe('signing in to a deactivated account', () => {
	for (const [lang, msgs, user, pass, button] of [
		['en', en, 'Username', 'Password', 'Log in'],
		['es', es, 'Usuario', 'Contraseña', 'Iniciar sesión']
	] as const) {
		it(`says that the account is deactivated (${lang})`, async () => {
			locale.set(lang);
			respondToLogin();
			const screen = render(LoginPage);

			await screen.getByLabelText(user).fill('ines');
			await screen.getByLabelText(pass, { exact: true }).fill('fake-right-pw');
			await screen.getByRole('button', { name: button }).click();

			await expect
				.element(screen.getByRole('alert'))
				.toHaveTextContent(msgs.login_error_account_inactive);
			await expect
				.element(screen.getByRole('alert'))
				.not.toHaveTextContent(msgs.login_error_backend_unavailable);
		});
	}
});
