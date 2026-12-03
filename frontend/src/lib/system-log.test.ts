// Settings › Diagnostics › System activity (NEH-452): the description says
// what the list holds, and every event the backend writes to system_logs is
// worded in the interface's language. The list below is every action the
// backend writes (grep the backend for log_event( and the writers that wrap
// it), with project_created, which older rows may still hold. An action this
// version does not know keeps the fallback: its name with spaces for the
// underscores. An entry from today shows its time; an older one its date as
// well, since the list can span days.
//
// Version: 0.4.0
import { describe, expect, it } from 'vitest';
import { describeLogEntry, formatLogTime, SYSTEM_LOG_LIMIT } from './system-log';
import { formatApiDate } from './format-date';
import { en } from './i18n/en';
import { es } from './i18n/es';

const ACTIONS = [
	'annotation_deleted',
	'camera_kind_changed',
	'camera_kind_cleared',
	'capture_counter_raised',
	'capture_format_mismatch',
	'capture_manifest_exported',
	'catalogue_backup_failed',
	'catalogue_backup_verified',
	'collection_created',
	'collection_deleted',
	'collection_moved',
	'collection_promoted',
	'collection_renamed',
	'collection_taken_back',
	'collections_moved',
	'default_project_set',
	'digitisation_list_imported',
	'digitisation_list_item_marked_done',
	'digitisation_list_item_unmarked',
	'export_started',
	'fisqua_decisions_applied',
	'fisqua_decisions_stale',
	'fisqua_object_missing',
	'fisqua_queue_applied',
	'image_upload_adopted',
	'image_upload_refused',
	'image_upload_run',
	'images_renumbered',
	'integrity_check',
	'kept_volumes_kept',
	'kept_volumes_released',
	'list_import_override',
	'login_failed',
	'login_success',
	'login_throttled',
	'missing_openings_marked',
	'missing_page_marked',
	'missing_record_closed',
	'missing_record_reopened',
	'network_forget',
	'network_join',
	'new_volume_started',
	'offsite_settings_refused',
	'offsite_settings_saved',
	'power_poweroff',
	'power_reboot',
	'preview_digests_backfilled',
	'project_created',
	'project_deleted',
	'project_rename_not_completed',
	'recapture_volume_completed',
	'rescan_volume_completed',
	'storage_activated',
	'storage_mount',
	'storage_reset',
	'storage_unmount',
	'testing_account_changed',
	'testing_account_created',
	'testing_expired_purged',
	'testing_purge_failed',
	'testing_purge_file_left',
	'testing_purge_item_failed',
	'testing_purge_root_unreadable',
	'testing_space_changed',
	'testing_space_cleared',
	'testing_usb_copy_ended',
	'testing_usb_copy_started',
	'unit_capture_key_changed',
	'unit_colour_card_shots_changed',
	'unit_default_language_changed',
	'unit_mode_changed',
	'unit_mode_initialised',
	'unit_mode_resent',
	'unit_projects_changed',
	'unit_timezone_changed',
	'user_activated',
	'user_created',
	'user_deactivated',
	'user_deleted',
	'user_password_changed',
	'user_password_set',
	'user_role_changed',
	'volume_captures_adopted',
	'volume_captures_adoption_completed_at_startup',
	'volume_captures_adoption_finish_pending',
	'volume_captures_adoption_not_restored',
	'volume_captures_adoption_outcome_unknown',
	'volume_captures_adoption_repaired',
	'volume_captures_adoption_reverted',
	'volume_captures_adoption_reverted_at_startup',
	'volume_captures_adoption_unfinished',
	'volume_code_override',
	'volume_created_override',
	'volume_freed',
	'volume_kept_on_unit',
	'volume_released_from_unit',
	'volume_rebuilt',
	'volume_restored'
];

function entry(
	action: string,
	fields: Partial<Record<'actor' | 'subject' | 'detail', string | null>> = {}
) {
	return {
		id: 1,
		created_at: '2026-12-01T10:00:00Z',
		level: 'INFO',
		category: 'system',
		action,
		actor: 'actor' in fields ? (fields.actor ?? null) : 'jefa',
		subject: 'subject' in fields ? (fields.subject ?? null) : 'asunto',
		detail: 'detail' in fields ? (fields.detail ?? null) : null
	};
}

describe('System activity', () => {
	it('asks for the 50 most recent events and says so', () => {
		expect(SYSTEM_LOG_LIMIT).toBe(50);
		expect(en.config_system_logs_desc(50)).toBe('The 50 most recent events, newest first.');
		expect(es.config_system_logs_desc(50)).toBe(
			'Los 50 eventos más recientes, del más nuevo al más antiguo.'
		);
	});

	for (const [lang, msgs] of [
		['en', en],
		['es', es]
	] as const) {
		it(`words every event the backend writes (${lang})`, () => {
			const unworded = ACTIONS.filter((action) => {
				const { text } = describeLogEntry(entry(action), msgs);
				return text.includes('_') || text.startsWith(action.replace(/_/g, ' '));
			});
			expect(unworded).toEqual([]);
		});
	}

	it('words each event differently in each language', () => {
		const same = ACTIONS.filter(
			(action) =>
				describeLogEntry(entry(action), en).text === describeLogEntry(entry(action), es).text
		);
		expect(same).toEqual([]);
	});

	it('keeps the fallback, with the detail, for an action it does not know', () => {
		expect(describeLogEntry(entry('something_new', { detail: 'x=1' }), en)).toEqual({
			text: 'something new asunto',
			detail: 'x=1'
		});
	});

	it('names the roles of a role change in the interface language', () => {
		const changed = entry('user_role_changed', { subject: 'ana', detail: 'reviewer -> operator' });
		expect(describeLogEntry(changed, en)).toEqual({
			text: 'jefa changed the role of ana from Reviewer to Operator.',
			detail: null
		});
		expect(describeLogEntry(changed, es)).toEqual({
			text: 'jefa cambió el rol de ana de Revisor a Operario.',
			detail: null
		});
	});

	it('says that a sign-in was refused for a deactivated account, old rows included', () => {
		for (const detail of ['account_inactive', 'cuenta inactiva']) {
			const failed = entry('login_failed', { actor: 'ines', subject: null, detail });
			expect(describeLogEntry(failed, en)).toEqual({
				text: 'Failed sign-in as ines: the account is deactivated.',
				detail: null
			});
		}
	});

	it('records no person for an event the system wrote', () => {
		const text = describeLogEntry(entry('catalogue_backup_verified', { actor: null }), en).text;
		expect(text).not.toContain('null');
		expect(text).toMatch(/^Captua /);
	});

	it('keeps the detail of an event whose wording does not hold it', () => {
		const tz = entry('unit_timezone_changed', { detail: 'UTC -> America/Bogota' });
		expect(describeLogEntry(tz, en)).toEqual({
			text: "jefa changed the unit's time zone.",
			detail: 'UTC -> America/Bogota'
		});
	});
});

describe('the time of an entry', () => {
	const now = new Date(2026, 11, 1, 15, 30, 0);
	const TIME = { hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false } as const;

	it('is the time alone for an entry from today', () => {
		const iso = new Date(2026, 11, 1, 9, 5, 7).toISOString();
		for (const locale of ['en', 'es'] as const) {
			expect(formatLogTime(iso, locale, now)).toBe(formatApiDate(iso, locale, TIME));
		}
		expect(formatLogTime(iso, 'en', now)).toMatch(/^\d{2}:\d{2}:\d{2}$/);
	});

	it('carries the date, in the interface language, for an entry of another day', () => {
		const iso = new Date(2026, 10, 28, 22, 40, 1).toISOString();
		for (const locale of ['en', 'es'] as const) {
			const text = formatLogTime(iso, locale, now);
			expect(text).toBe(
				`${formatApiDate(iso, locale, { day: 'numeric', month: 'short' })} ${formatApiDate(iso, locale, TIME)}`
			);
		}
		expect(formatLogTime(iso, 'en', now)).toMatch(/^Nov 28 /);
		expect(formatLogTime(iso, 'es', now)).toMatch(/^28 de nov/);
	});

	it('names the year for an entry of another year', () => {
		const iso = new Date(2025, 11, 31, 23, 0, 0).toISOString();
		expect(formatLogTime(iso, 'en', now)).toMatch(/^Dec 31, 2025 /);
	});

	it('reads a naive API datetime as UTC', () => {
		const utc = '2026-12-01T09:05:07';
		expect(formatLogTime(utc, 'en', now)).toBe(formatApiDate(`${utc}Z`, 'en', TIME));
	});
});
