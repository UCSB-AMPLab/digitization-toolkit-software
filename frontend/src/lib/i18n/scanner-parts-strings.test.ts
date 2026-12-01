// NEH-335: texts shown on every unit assume no particular scanner. The
// capture key is "the capture key" / "la tecla de captura", sent by the
// keyboard or by another device; no text names a pedal, a glass plate, the
// scanner's light or a camera's shutter button and USB cable, which some
// units do not have.
//
// Version: 0.4.0
import { describe, expect, it } from 'vitest';
import { es } from './es';
import { en } from './en';

const KEYS = [
	'lv_capture_key_desc',
	'lv_capture_key_learn',
	'lv_capture_key_learning',
	'lv_capture_key_note',
	'lv_capture_key_modifier_only',
	'focus_test_step_take',
	'focus_no_focus_light',
	'col_err_glare_gloss',
	'col_err_debris_gloss',
	'dash_camera_missing_hint',
	'lv_camera_missing'
] as const;

function text(value: unknown): string {
	return typeof value === 'function'
		? String((value as (x: string) => string)('X'))
		: String(value);
}

describe('texts shown on every unit', () => {
	it('name no pedal, glass, scanner light or shutter button in English', () => {
		for (const key of KEYS) {
			expect(text(en[key]), key).not.toMatch(/pedal|glass|scanner light|shutter|USB cable/i);
		}
	});

	it('name no pedal, vidrio, luz del equipo or disparador in Spanish', () => {
		for (const key of KEYS) {
			expect(text(es[key]), key).not.toMatch(/pedal|vidrio|luz del equipo|disparador|cable USB/i);
		}
	});

	it('call the capture key by the name Settings gives it', () => {
		expect(en.focus_test_step_take).toMatch(/^Press the capture key or "Take test captures"\./);
		expect(es.focus_test_step_take).toMatch(
			/^Presiona la tecla de captura o "Hacer capturas de prueba"\./
		);
	});

	it('ask for a single key press from a device other than the keyboard', () => {
		expect(en.lv_capture_key_note).toMatch(
			/If a device other than the keyboard sends this key, set it to send a single key press, not a macro or a repeat\.$/
		);
	});

	it('speak of the capture key as the key the person presses', () => {
		expect(en.lv_capture_key_desc).toBe(
			'The key you press to take a capture on the capture screen. You can press it on the keyboard or send it from another device. The unit keeps it for every browser.'
		);
		expect(en.lv_capture_key_modifier_only('Shift')).toBe(
			'That device only sent Shift. Press the key you want to assign, not just a modifier.'
		);
		expect(es.lv_capture_key_desc).toBe(
			'La tecla que presionas para hacer una captura en la pantalla de captura. Puedes presionarla en el teclado o enviarla desde otro dispositivo. Este ajuste es del equipo y vale en todos los navegadores.'
		);
		expect(es.lv_capture_key_modifier_only('Shift')).toBe(
			'El dispositivo solo envió Shift. Presiona la tecla que quieres asignar, no solo una tecla modificadora.'
		);
	});

	it('ask any camera to be on and connected when it is missing', () => {
		expect(en.lv_camera_missing).toBe(
			'Camera not detected. Check that the camera is on and connected, then press "Reconnect cameras".'
		);
		expect(es.lv_camera_missing).toBe(
			'Cámara no detectada. Revisa que la cámara esté encendida y conectada, y luego presiona "Reconectar cámaras".'
		);
	});
});
