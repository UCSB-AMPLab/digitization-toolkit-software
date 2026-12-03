// The line the Users page shows for a refused change to a user (NEH-451),
// read from the refusal's `detail.code` (app/api/auth.py), or from the field
// a 422 validation answer names, never from the backend's English text:
//
//   username_or_email_exists (409), own_role_change, own_deactivation,
//   own_deletion, last_active_admin (400), user_not_found (404),
//   testing_account (409), password_too_short and password_invalid (422),
//   and a 422 whose detail is pydantic's list, on `email` or `password`.
//
// Anything else gets `fallback`, the form's generic line.
//
// No import of api.ts, so this module runs in the node test project.
//
// Version: 0.4.0

import type { Messages } from './i18n';
import { PASSWORD_MIN_LENGTH } from './password-rule';

function detailOf(error: unknown): unknown {
	return (error as { detail?: unknown } | null)?.detail;
}

function statusOf(error: unknown): unknown {
	return (error as { status?: unknown } | null)?.status;
}

/** The fields a 422 validation answer (pydantic's list of errors) names. */
function invalidFields(detail: unknown): string[] {
	if (!Array.isArray(detail)) return [];
	return detail.flatMap((entry) => {
		const loc = (entry as { loc?: unknown } | null)?.loc;
		return Array.isArray(loc) ? loc.filter((part): part is string => typeof part === 'string') : [];
	});
}

export function userRefusalText(error: unknown, msgs: Messages, fallback: string): string {
	const detail = detailOf(error);
	const code =
		typeof detail === 'object' && detail !== null && !Array.isArray(detail)
			? (detail as { code?: unknown }).code
			: undefined;
	switch (code) {
		case 'username_or_email_exists':
			return msgs.users_err_exists;
		case 'own_role_change':
			return msgs.users_err_own_role;
		case 'own_deactivation':
			return msgs.users_err_own_deactivation;
		case 'own_deletion':
			return msgs.users_err_own_deletion;
		case 'last_active_admin':
			return msgs.users_err_last_admin;
		case 'user_not_found':
			return msgs.users_password_err_user_not_found;
		case 'testing_account':
			return msgs.users_err_testing_account;
		case 'password_too_short':
			return msgs.common_password_too_short(PASSWORD_MIN_LENGTH);
		case 'password_invalid':
			return msgs.users_password_err_invalid;
	}
	if (statusOf(error) === 422) {
		const fields = invalidFields(detail);
		if (fields.includes('email')) return msgs.users_val_email_format;
		if (fields.includes('password')) return msgs.users_password_err_invalid;
	}
	return fallback;
}
