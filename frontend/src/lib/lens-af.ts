// A capture refused because a lens reads AF (NEH-335): the backend's 409
// `lens_on_af` (app/api/cameras.py) carries `cameras`, the indices of the
// cameras whose lens reads AF. The capture screen asks the operator, in one
// dialog for every path that captures, whether to capture anyway; "Capture
// anyway" sends the same capture again with `allow_lens_af`, which the
// backend accepts for that request only.
//
// The dialog and the messages name a camera by the page it takes, as
// lv_camera_in_sentence does: 'left' is the camera on the left camera index
// (the right camera), 'right' the other one; 'both' for two cameras, and
// 'single' in single-camera mode. No import of api.ts, so the tests run in
// plain node: errors are matched by shape (`status`, `detail`).
//
// Version: 0.4.0

export type LensAfSide = 'left' | 'right' | 'both' | 'single';

/** The cameras a 409 `lens_on_af` names, or null for any other error. */
export function lensAfCameras(error: unknown): number[] | null {
	if (typeof error !== 'object' || error === null) return null;
	if ((error as { status?: unknown }).status !== 409) return null;
	const detail = (error as { detail?: unknown }).detail;
	if (typeof detail !== 'object' || detail === null) return null;
	const { code, cameras } = detail as { code?: unknown; cameras?: unknown };
	if (code !== 'lens_on_af' || !Array.isArray(cameras) || cameras.length === 0) return null;
	if (!cameras.every((c) => typeof c === 'number')) return null;
	return cameras as number[];
}

/** The page of the cameras that read AF, for the dialog and the messages. */
export function lensAfSide(
	cameras: number[],
	leftCameraIndex: number,
	single: boolean
): LensAfSide {
	if (single) return 'single';
	if (cameras.length > 1) return 'both';
	return cameras[0] === leftCameraIndex ? 'left' : 'right';
}
