// The lines of Settings › Diagnostics › System activity (NEH-452): the
// SYSTEM_LOG_LIMIT most recent rows of system_logs, newest first, each
// worded in the interface's language from its action (`log_event_<action>`
// in the catalogues), with the person who acted (`actor`, or "system" for
// an event Captua wrote) and what it acted on (`subject`).
//
// The backend's `detail` is free text in English, kept beside the wording
// unless the wording already holds it: a role change names the old and the
// new role, translated, and a sign-in refused for a deactivated account
// says so (detail `account_inactive`, or `cuenta inactiva`, which older rows
// hold). An action this version does not know is shown as its name with
// spaces for the underscores.
//
// Each entry's time is the time alone for an entry from today, and the date
// before it for an older one, with the year when it is not this year
// (formatLogTime), in the interface language's format (format-date.ts).
//
// No import of api.ts, so this module runs in the node test project.
//
// Version: 0.4.0

import type { Messages } from './i18n';
import { formatApiDate } from './format-date';
import { parseApiDate } from './pipeline';

export const SYSTEM_LOG_LIMIT = 50;

/** The fields of a GET /system/logs row the wording reads. */
export interface LogRow {
	action: string;
	actor: string | null;
	subject: string | null;
	detail: string | null;
}

export interface LogLine {
	text: string;
	/** The backend's detail, when the wording does not already hold it. */
	detail: string | null;
}

type Wording = string | ((actor: string, subject: string) => string);

const INACTIVE_DETAILS = new Set(['account_inactive', 'cuenta inactiva']);

function roleName(role: string, msgs: Messages): string {
	const names: Record<string, string> = {
		admin: msgs.role_admin,
		operator: msgs.role_operator,
		reviewer: msgs.role_reviewer,
		testing: msgs.role_testing
	};
	return names[role] ?? role;
}

export function describeLogEntry(log: LogRow, msgs: Messages): LogLine {
	const actor = log.actor ?? msgs.log_actor_system;
	const subject = log.subject ?? '';
	const detail = log.detail || null;

	if (log.action === 'login_failed' && detail && INACTIVE_DETAILS.has(detail)) {
		return { text: msgs.log_event_login_failed_inactive(actor), detail: null };
	}
	if (log.action === 'user_role_changed') {
		const roles = detail?.match(/^\s*(\S+)\s*->\s*(\S+)\s*$/);
		if (roles) {
			return {
				text: msgs.log_event_user_role_changed(
					actor,
					subject,
					roleName(roles[1], msgs),
					roleName(roles[2], msgs)
				),
				detail: null
			};
		}
		return { text: msgs.log_event_user_role_changed(actor, subject), detail };
	}

	const wording = (msgs as unknown as Record<string, Wording | undefined>)[
		`log_event_${log.action}`
	];
	if (wording === undefined) {
		const name = log.action.replace(/_/g, ' ');
		return { text: subject ? `${name} ${subject}` : name, detail };
	}
	return {
		text: typeof wording === 'function' ? wording(actor, subject) : wording,
		detail
	};
}

const TIME: Intl.DateTimeFormatOptions = {
	hour: '2-digit',
	minute: '2-digit',
	second: '2-digit',
	hour12: false
};

/** When an entry was written: its time, with its date before it when it is not from `now`'s day. */
export function formatLogTime(iso: string, locale: 'es' | 'en', now: Date = new Date()): string {
	const at = parseApiDate(iso);
	if (Number.isNaN(at.getTime())) return iso;
	const time = formatApiDate(iso, locale, TIME);
	if (at.toDateString() === now.toDateString()) return time;
	const day: Intl.DateTimeFormatOptions = { day: 'numeric', month: 'short' };
	if (at.getFullYear() !== now.getFullYear()) day.year = 'numeric';
	return `${formatApiDate(iso, locale, day)} ${time}`;
}
