// Version: 0.3.0

import { describe, expect, it } from 'vitest';
import { cookieLocale, LOCALE_COOKIE, localeCookies, localeFromCookies } from './index';

const jar = (values: Record<string, string>) => (name: string) => values[name];

describe('cookieLocale', () => {
	it("is null with no usable cookie, so the server can use the unit's language", () => {
		expect(cookieLocale(jar({}))).toBeNull();
		expect(cookieLocale(jar({ [LOCALE_COOKIE]: 'fr' }))).toBeNull();
		expect(cookieLocale(jar({ dtk_locale: 'en' }))).toBeNull();
	});
});

describe('localeFromCookies', () => {
	it('reads the current cookie', () => {
		expect(localeFromCookies(jar({ [LOCALE_COOKIE]: 'en' }))).toBe('en');
	});

	it('does not read the old dtk_locale cookie', () => {
		expect(localeFromCookies(jar({ dtk_locale: 'en' }))).toBe('es');
		expect(localeFromCookies(jar({ [LOCALE_COOKIE]: 'fr', dtk_locale: 'en' }))).toBe('es');
	});

	it('uses the default when neither is set', () => {
		expect(localeFromCookies(jar({}))).toBe('es');
	});

	it('names the cookie as expected', () => {
		expect(LOCALE_COOKIE).toBe('captua_locale');
	});
});

describe('localeCookies', () => {
	it('writes the current name only', () => {
		const attrs = '; path=/; max-age=31536000; samesite=lax';
		expect(localeCookies('en')).toEqual([`captua_locale=en${attrs}`]);
	});
});
