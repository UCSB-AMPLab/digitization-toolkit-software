// NEH-339: the focus check's strings. The term is "test capture" /
// "captura de prueba", as on the dashboard (dash_camera_capture_*), made
// with "hacer" in Spanish. The wording assumes no particular scanner
// (NEH-335): it names no glass and no light of the scanner, and says what
// the person does, or what happened, in terms of the page and the camera.
//
// Version: 0.4.0
import { describe, expect, it } from 'vitest';
import { es } from './es';
import { en } from './en';

const focusStrings = (catalogue: Record<string, unknown>) =>
	Object.entries(catalogue)
		.filter(([key]) => key.startsWith('focus_'))
		.map(([key, value]) => [
			key,
			typeof value === 'function'
				? String((value as (...a: unknown[]) => string)(27, 35))
				: String(value)
		]);

describe('focus check strings', () => {
	it('say capture, never picture or foto', () => {
		for (const [key, text] of focusStrings(en)) expect(text, key).not.toMatch(/picture/i);
		for (const [key, text] of focusStrings(es))
			expect(text, key).not.toMatch(/\bfotos?\b|\btomar\b|\btoma\b/i);
	});

	it('English', () => {
		expect(en.focus_test_title).toBe('Test captures');
		expect(en.focus_take).toBe('Take test captures');
		expect(en.focus_take_again).toBe('Take again');
		expect(en.focus_taking(4)).toBe('Taking the test captures… 4 s');
		expect(en.focus_test_failed()).toBe('Could not take the test capture');
		expect(en.focus_test_failed('the camera is not connected')).toBe(
			'Could not take the test capture: the camera is not connected'
		);
		expect(en.focus_test_empty).toBe('No test capture yet');
		expect(en.focus_test_step_take).toBe(
			'Press the capture key or "Take test captures". Each camera focuses and then captures; this can take up to 20 seconds.'
		);
		expect(en.focus_test_step_zoom).toBe(
			'Zoom in on both captures: the text on the page must be sharp.'
		);
		expect(en.focus_test_step_again).toBe('If it is not, take the captures again.');
		expect(en.focus_test_not_saved).toBe('These captures are not saved.');
		expect(en.focus_focal_mismatch(27, 35)).toMatch(
			/until they match, then take the captures again\.$/
		);
		expect(en.focus_no_focus_lead).toBe(
			'The camera could not focus and did not capture. Check that:'
		);
		expect(en.focus_no_focus_again).toBe('Then take the captures again.');
		expect(en.focus_test_step_hold).toBe(
			'Hold the page flat under the cameras, as you do to capture, and keep it still.'
		);
		expect(en.focus_no_focus_glass).toBe('the page is held flat and still');
		expect(en.focus_af_step_light).toBe(
			'Make sure there is enough light on the page, open the book where both pages have text and put it under the cameras. Do not use a blank page: the camera could not focus on it.'
		);
	});

	it('Spanish', () => {
		expect(es.focus_test_title).toBe('Capturas de prueba');
		expect(es.focus_take).toBe('Hacer capturas de prueba');
		expect(es.focus_take_again).toBe('Repetir las capturas');
		expect(es.focus_taking(4)).toBe('Haciendo las capturas de prueba… 4 s');
		expect(es.focus_test_failed()).toBe('No se pudo hacer la captura de prueba');
		expect(es.focus_test_failed('la cámara no está conectada')).toBe(
			'No se pudo hacer la captura de prueba: la cámara no está conectada'
		);
		expect(es.focus_test_empty).toBe('Todavía no hay captura de prueba');
		expect(es.focus_test_step_take).toBe(
			'Presiona la tecla de captura o "Hacer capturas de prueba". Cada cámara enfoca y luego hace la captura; esto puede tardar hasta 20 segundos.'
		);
		expect(es.focus_test_step_zoom).toBe(
			'Acerca las dos capturas y revisa que el texto de la página se vea nítido.'
		);
		expect(es.focus_test_step_again).toBe('Si el texto no se ve nítido, repite las capturas.');
		expect(es.focus_test_not_saved).toBe('Captua no guarda estas capturas.');
		expect(es.focus_focal_mismatch(27, 35)).toMatch(
			/hasta que las dos cifras coincidan y repite las capturas\.$/
		);
		expect(es.focus_no_focus_lead).toBe(
			'La cámara no pudo enfocar y no hizo la captura. Revisa que:'
		);
		expect(es.focus_no_focus_again).toBe('Luego repite las capturas.');
		expect(es.focus_test_step_hold).toBe(
			'Sostén la página plana debajo de las cámaras, como cuando capturas, y mantenla quieta.'
		);
		expect(es.focus_no_focus_glass).toBe('la página esté plana y quieta');
		expect(es.focus_af_step_light).toBe(
			'Asegúrate de que haya suficiente luz sobre la página, abre el libro en un par de páginas con texto y ponlo debajo de las cámaras. No uses una página en blanco: la cámara no podría enfocarla.'
		);
	});

	it('the lowered-part name is gone', () => {
		expect('focus_no_focus_lowered' in es).toBe(false);
		expect('focus_no_focus_lowered' in en).toBe(false);
	});
});

// NEH-335: the lens-on-AF question assumes no particular scanner, so it
// names no glass.
describe('the lens-on-AF question', () => {
	const SIDES = ['left', 'right', 'both', 'single'] as const;

	it('names no glass in either language', () => {
		for (const side of SIDES) {
			expect(en.lv_af_body(side)).not.toMatch(/glass/i);
			expect(es.lv_af_body(side)).not.toMatch(/vidrio/i);
		}
	});

	it('says the camera can focus on something other than the page', () => {
		expect(en.lv_af_body('both')).toBe(
			'Both cameras read AF. With the lenses on AF, the cameras can focus on something other than the page.'
		);
		expect(en.lv_af_body('left')).toBe(
			'The right camera reads AF. With the lens on AF, the camera can focus on something other than the page.'
		);
		expect(es.lv_af_body('both')).toBe(
			'Las dos cámaras marcan AF. Con los lentes en AF, las cámaras pueden enfocar algo distinto de la página.'
		);
		expect(es.lv_af_body('single')).toBe(
			'La cámara marca AF. Con el lente en AF, la cámara puede enfocar algo distinto de la página.'
		);
	});
});

describe('the focus check names no glass and no scanner light (NEH-335)', () => {
	const KEYS = ['focus_test_step_hold', 'focus_no_focus_glass', 'focus_af_step_light'] as const;

	it('in either language', () => {
		for (const key of KEYS) {
			expect(en[key]).not.toMatch(/glass|scanner light/i);
			expect(es[key]).not.toMatch(/vidrio|luz del equipo/i);
		}
	});
});
