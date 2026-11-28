// Version: 0.4.0

import { describe, expect, it } from 'vitest';
import { en } from './i18n/en';
import { es } from './i18n/es';
import { lensAfCameras, lensAfSide } from './lens-af';
import { captureErrorText } from './capture-errors';

class ApiError extends Error {
	detail?: unknown;
	status?: number;
	constructor(message: string, detail?: unknown, status?: number) {
		super(message);
		this.name = 'ApiError';
		this.detail = detail;
		this.status = status;
	}
}

const refusal = (cameras: unknown) =>
	new ApiError('English', { code: 'lens_on_af', message: 'English', cameras }, 409);

describe('lensAfCameras', () => {
	it('answers the cameras of a 409 lens_on_af', () => {
		expect(lensAfCameras(refusal([1]))).toEqual([1]);
		expect(lensAfCameras(refusal([0, 1]))).toEqual([0, 1]);
	});

	it('answers null for anything else', () => {
		expect(lensAfCameras(new ApiError('x', { code: 'lens_on_af', cameras: [0] }, 422))).toBeNull();
		expect(lensAfCameras(new ApiError('x', { code: 'colour_card_pending' }, 409))).toBeNull();
		expect(lensAfCameras(refusal('0'))).toBeNull();
		expect(lensAfCameras(refusal([]))).toBeNull();
		expect(lensAfCameras(new Error('x'))).toBeNull();
		expect(lensAfCameras(null)).toBeNull();
	});
});

describe('lensAfSide', () => {
	it('names the page of the camera that reads AF', () => {
		expect(lensAfSide([0], 0, false)).toBe('left');
		expect(lensAfSide([1], 0, false)).toBe('right');
		expect(lensAfSide([0], 1, false)).toBe('right');
		expect(lensAfSide([1], 1, false)).toBe('left');
	});

	it('says both for two cameras, and single in single-camera mode', () => {
		expect(lensAfSide([0, 1], 0, false)).toBe('both');
		expect(lensAfSide([0], 0, true)).toBe('single');
	});
});

describe('captureErrorText: lens_on_af', () => {
	it("shows the catalogue's message for the camera that reads AF, never the backend's text", () => {
		for (const msgs of [en, es]) {
			expect(captureErrorText(refusal([1]), msgs, 'operator', false, 0)).toBe(
				msgs.lv_err_lens_af('right')
			);
			expect(captureErrorText(refusal([1]), msgs, 'operator', false, 1)).toBe(
				msgs.lv_err_lens_af('left')
			);
			expect(captureErrorText(refusal([0, 1]), msgs, 'operator', false, 0)).toBe(
				msgs.lv_err_lens_af('both')
			);
			expect(captureErrorText(refusal([0]), msgs, 'operator', true)).toBe(
				msgs.lv_err_lens_af('single')
			);
		}
	});
});
