<script lang="ts">
	// Capture screen, at /live-preview?projectId=X&collectionId=Y (optionally
	// &recordId=Z). The page holds the state its children share — camera mode,
	// exposure values, per-camera rotation, the volume's records — and passes it
	// down as props; `CameraControls`, `LiveViewport`, `ThumbnailStrip` and
	// `ImageViewerModal` do the rendering. Admin, operator and the testing
	// account may use it; a reviewer is redirected (role guard in `onMount`,
	// NEH-66). The testing account (NEH-391) reads neither the digitisation
	// lists nor the recapture summary, and is shown no control that saves the
	// camera set-up; when the cameras need set-up, a note blocks its screen. When the
	// volume is an item of a stored digitisation list, `CaptureInstruction`
	// shows that item's notes and action under the top bar: the item of the
	// newest list for this volume (GET /imports/digitisation-lists), or, when
	// no list has one, the notes the import kept in the volume's
	// custom_attributes.
	//
	// The recapture turn (0.2.0), from GET /records/to-retake/summary: an
	// empty volume while the turn is `recaptures` gets the block panel instead
	// of the capture controls (an admin may capture anyway), and an empty
	// volume while the turn is `new` gets the green band that says it may be
	// started. Opened with the `recordId` of a rejected record, the screen
	// guides the operator through the volume's rejected records in sequence
	// order: each successful retake opens the next, "Saltar por ahora" defers
	// the record to the back, and the end panel shows once the volume has
	// nothing pending. A failed reload after a retake pauses the guide with a
	// retry; until the next state is on screen, ordinary capture stays blocked.
	// While the guide is open, the thumbnails of the next record or two are
	// loaded ahead, so that the next modal, which opens on thumbnails, shows
	// them at once (0.3.1). Full-size images are never loaded ahead.
	//
	// Capturing into a placeholder (NEH-317): a record for a whole opening
	// never captured (missing_side 'both') opens in the same modal, which
	// shows where the opening goes between its neighbours, the note (under
	// "From Fisqua review" when it came from a Fisqua request), what it should
	// hold, the line that separates order from file names, and a link to the
	// close dialog. It is always filled by a dual capture into the record.
	// After that capture the modal asks whether another opening is missing
	// there: "Capture another here" inserts a new record right after the one
	// just filled (afterRecordId) and asks again; "That was the last one" goes
	// on as a retake does (the guide's next record, or back to the volume).
	// Closing the placeholder goes on the same way. The app has no folio for
	// a record and no next capture number for a volume, so the texts that
	// would name them use their variants without (cap_title, cap_another_q,
	// cap_order_note); the record the opening goes after is named by its
	// sequence. Going on from the after-panel keeps the modal locked, with no
	// Capture, until the guide has moved on (`leaving`). After the fill and
	// after each "Capture another here" the records are read again, and the
	// panel describes the next slot: after
	// the record filled last. While the after-panel shows, Skip is disabled;
	// Close goes on as "That was the last one" does, and nothing closes the
	// modal while "Capture another here" runs. Both dual captures send the
	// same left_camera_index as the viewport (the `swapped` state, bound to
	// LiveViewport), and "Capture another here" the default record title
	// (NEH-181), as the viewport's capture does.
	//
	// The focus check (NEH-339): on a unit whose capabilities report DSLR
	// settings, "Refocus" in the viewport opens RefocusModal, and the page
	// opens it by itself when the screen is opened or the tab comes back into
	// view and no check or capture is recorded since the sign-in, or the last
	// one is more than 15 minutes old (src/lib/focus-check.ts). Closing it,
	// completed or skipped, and every capture made here record the activity.
	// While it is open the capture key and the pedal do not capture.
	//
	// The camera check (NEH-339): "Check cameras" in the top bar opens
	// CameraCheck over the screen, with the same left camera as the viewport;
	// only the operator opens it and closes it. While it is open the capture
	// key and the pedal take no capture, and the focus check waits. Its
	// "Refocus" counts as a focus check done. It shows each capture at the
	// camera's rotation here, and its "Turn" goes through
	// handleRotateDegChange, so it is saved as the viewport's rotate buttons
	// save it.
	//
	// Which camera is which (NEH-343): the page asks GET /cameras/setup on
	// loading, once it has its devices, after "Reconnect cameras", when the camera check
	// opens, when the tab comes back into view, after a device listing
	// that reports other bodies than the one before, and after a capture from
	// LiveViewport, a retake or a "Capture another here" the backend refused
	// with 409 camera_setup_needed (NEH-427) for any reason but a camera list
	// it could not read; never on a timer. When
	// set-up is needed, WhichCamera opens by itself over everything and
	// cannot be dismissed, and nothing here captures: LiveViewport's capture
	// button is disabled and its capture key ignored (captureBlocked, and
	// otherModalOpen), a retake or placeholder capture is refused with the
	// step's message, and the camera check and the Refocus dialog under the
	// step leave their capture key to it (dialogsAbove in src/lib/dialog.ts).
	// Capture is held the same way, with nothing shown, from loading until the
	// newest set-up request outstanding has settled (captureHeld); a 404
	// counts as an answer (no set-up needed), and so does a newest request
	// that fails otherwise, which ends the hold and leaves capture as before.
	// A read that fails keeps the last answer. "Change which camera is which"
	// in the camera check's details opens the same step by hand, cancellable,
	// over the check. A save returns to where the operator was. While set-up
	// is needed the step's "Leave the capture screen" goes where the top
	// bar's back button goes (handleBack); coming back shows the step again.
	// The saved roles decide left and right: when set-up is not needed and the set-up's confirmed pair names two bodies that the
	// latest listing has (leftIndexFromRoles), `swapped` is set from them, and
	// LiveViewport hides its swap control (swapLocked). They order the pair in
	// either mode; in single-camera mode LiveViewport's pane, preview and
	// capture use camera 0 whatever `swapped` says, and `swapped` is kept for
	// the return to dual mode. Everything that reads leftCameraIndex
	// then follows the roles. With an old backend, or without a confirmed
	// pair, `swapped` and the control are as before. `swapped` is not stored.
	//
	// What the capture screen knows about the cameras' set-up and roles
	// (cameraSetup, setupAnswered) changes only through answers, and an answer
	// is applied only if no newer answer has been applied or is outstanding
	// from a later start. Why the writers below are complete:
	// - Only two kinds of answer carry roles: GET /cameras/setup and the
	//   answer to a save (PUT /cameras/roles). Device listings carry none that
	//   is read here: leftIndexFromRoles takes the roles from the set-up's
	//   confirmed pair and reads a listing only for each body's index, so a
	//   listing, whenever it started, cannot put roles from before a save back.
	//   Listings still reach `devices` and the rotations as they arrive.
	// - Set-up reads are ordered by newestOnly (readSetup): only the newest
	//   read's answer is assigned; checkSetup ends the first hold only once
	//   the newest request outstanding has settled, so an overtaken read's
	//   failure ends nothing.
	// - A save's answer takes its place in the same order (rolesSaved calls
	//   readSetup.supersede()): every read started before that answer arrived
	//   is discarded, and a read started after it is newer and counts.
	// So cameraSetup is written only in readSetup's apply and in rolesSaved,
	// and setupAnswered only in checkSetup and rolesSaved. rolesLeft is
	// derived from cameraSetup and `devices`, and `swapped` follows it in one
	// effect, only while it is not null.
	//
	// A capture that ends in a timeout (NEH-381), from a retake, a
	// placeholder's fill or "Capture another here", is not reported as failed:
	// the backend may have stored it (src/lib/capture-check.ts). Every capture
	// request carries a fresh client_capture_id (NEH-401). The modal says the
	// capture may have been saved and stays locked, its capture still
	// running, while the page asks the backend for that id every 5 s
	// (pageCapture). Stored, the screen goes on as after a successful capture;
	// not saved, the modal shows that no capture was saved, as it shows a
	// failure; and when the check cannot learn the outcome, it says so.
	// LiveViewport checks its own captures the same way.
	//
	// The records the screen knows the volume holds (`known`,
	// createKnownRecords) are those of every successful read of the records
	// plus every record a capture answer has confirmed since. One gate
	// (`captureGate`, createCaptureGate) is held while any capture is in
	// flight or being checked; every entry point asks it: LiveViewport's
	// button and capture key take it, a capture made here takes it
	// (pageCapture), and the image window's capture buttons, "Capture another
	// here", the thumbnails, "Check cameras" and "Refocus" (the two dialogs
	// with test captures of their own) are disabled while it is held
	// (`captureBusy`). A request and a read belong to the volume they began in:
	// an answer that arrives after the volume changed, or after the screen
	// went, shows nothing and starts no check, and a read of the records is
	// assigned only for the volume it was made for. Leaving the screen, or
	// another volume, stops a check and the still-working timer. No capture
	// starts until the volume's records have been read once (`known.ready`,
	// which the gate itself requires; an empty list counts); the capture
	// controls stay disabled until then, and a read that failed before any
	// succeeded shows lv_records_unread with a retry. Another volume on the
	// same screen clears every piece of state that names a record of the old
	// one (leaveVolume) and reads the new one's records; a request that names a
	// record the current volume's known records lack is not sent.
	//
	// An upside-down camera (NEH-389): a turn through handleRotateDegChange,
	// the one writer every rotation control calls, that leaves a camera's
	// orientation 180° from its role's default (`default_orientation` in the
	// device rows), while the saved roles decide the pages (rolesLeft), marks
	// that camera; the notice under the viewer shows while a marked camera is
	// still 180° off, says the cameras may be stored the wrong way round, and
	// opens the camera step. "Close" clears the marks; the next such turn
	// marks again. It holds no capture. Without `default_orientation` (an
	// older backend) nothing is marked; the testing account turns nothing.
	//
	// "Retake the last opening" (NEH-388): the page keeps the record captured
	// or retaken last on this screen (`lastRecordId`): set by every capture
	// answer or check that confirmed a record in this volume (LiveViewport's,
	// through captureCheck.confirmed, and the page's own, through
	// pageCapture), cleared by another volume. LiveViewport shows the button
	// beside the capture button while that record is among the volume's
	// records in a status the backend retakes (captured or rejected), is not
	// an open placeholder, and was captured in the mode on screen. Its
	// Confirm goes through handleRetake and retake, the image window's path,
	// with the same gate and timeout check; it stays on this screen afterwards.
	//
	// Colour card shots (NEH-340): once the camera set-up is known and needs
	// nothing, the page reads whether the volume is asked for colour card
	// shots (ColourCardCheck, colour-card-check.svelte.ts), holding capture
	// until that read has settled, and opens ColourCardStep over the screen
	// when it is; capture stays held (captureBlocked, otherModalOpen, and the
	// retake and placeholder paths) until the step is answered. The state is
	// read again when the camera panel is closed, when the camera check or
	// the Refocus dialog closes, and when the tab comes back into view: the
	// places where exposure or zoom can have changed; and after a capture
	// from LiveViewport or a "Capture another here" the backend refused with
	// 409 colour_card_pending (NEH-425).
	// Nothing is read for the
	// testing account, a testing volume, a volume without a stem or with the
	// unit's setting off.
	//
	// A lens on AF (NEH-335): a capture from any path (LiveViewport's, a
	// retake, "Retake the last opening", "Capture another here") that the
	// backend refuses with 409 lens_on_af opens one dialog (LensAfDialog,
	// askCaptureAnyway), which names the camera by its page. "Capture anyway"
	// sends the same capture again with allow_lens_af and a fresh
	// client_capture_id, once; "Cancel" sends nothing more, and the path
	// shows the refusal's message where it shows its errors. Each attempt
	// belongs to one visit of a volume: `visit` goes up on every change of
	// volume and when the screen goes, and every path records it when its
	// attempt starts. The dialog opens, and its answer, the resend and the
	// refusal's message apply, only while `visit` is still the recorded one;
	// otherwise the attempt ends silently, its gate released, even after a
	// return to the same volume. A change of visit also answers an open
	// dialog "no" and closes it.
	//
	// The same rule holds for the screen's reads (NEH-440): the volume read on
	// arrival, the stem read again after a 409, and the reads after a retake,
	// in the guide or out of it, apply their answer only while the visit they
	// started in is current.
	//
	// Version: 0.4.0

	import { onDestroy, onMount, tick, untrack } from 'svelte';
	import { focusCheckNeeded, recordFocusActivity } from '$lib/focus-check';
	import { page } from '$app/stores';
	import { goto } from '$app/navigation';
	import { authStore, userRole } from '$lib/stores/auth';
	import { requireSession, savedUser } from '$lib/stores/session';
	import {
		canCapture,
		canOverrideRecaptureTurn,
		canSaveCameraSetup,
		ensureUnit,
		inTestingSpace,
		projectsShownIn,
		stemFormTarget,
		takesPartInWorkflow,
		unitState
	} from '$lib/unit-mode';
	import {
		camerasApi,
		recordsApi,
		projectsApi,
		collectionsApi,
		importsApi,
		type Record as ApiRecord,
		type CameraDevice,
		type CaptureResponse,
		type CameraRolesResponse,
		type CameraSetup,
		type QueueItem,
		type RetakeSummary,
		type RetakeSummaryVolume
	} from '$lib/api';
	import { cameraStatus } from '$lib/stores/cameras';
	import { m } from '$lib/i18n';
	import {
		seedRotation,
		createOrientationSaver,
		canSaveRotation,
		settlePendingRotations
	} from '$lib/camera-orientation';
	import { isConflict, needsStem } from '$lib/volume-stem';
	import {
		CaptureFailed,
		captureErrorText,
		refusalReread,
		isRecordChanged,
		unknownOutcomeOf
	} from '$lib/capture-errors';
	import {
		createCaptureGate,
		createKnownRecords,
		createReconciler,
		mayReport,
		runPageCapture,
		type CaptureAttempt,
		type CaptureGate
	} from '$lib/capture-check';
	import type { CaptureNotice } from '$lib/stores/cameras';
	import {
		captureInstruction,
		instructionForVolume,
		retakeUrl,
		type CaptureInstruction as Instruction
	} from '$lib/queue';
	import {
		deferToBack,
		folioHint,
		guideNextId,
		guideOrder,
		preferredRetakeVolume,
		readRetakeSummary
	} from '$lib/recapture-turn';
	import { defaultRecordTitle } from '$lib/record-title';
	import { newestOnly } from '$lib/newest-only';

	import TopBar from './TopBar.svelte';
	import CameraControls from './CameraControls.svelte';
	import LiveViewport from './LiveViewport.svelte';
	import ThumbnailStrip from './ThumbnailStrip.svelte';
	import ImageViewerModal from './ImageViewerModal.svelte';
	import CaptureInstruction from './CaptureInstruction.svelte';
	import RefocusModal from './RefocusModal.svelte';
	import CameraCheck from './CameraCheck.svelte';
	import WhichCamera from './WhichCamera.svelte';
	import CameraKindNotice from '$lib/components/CameraKindNotice.svelte';
	import { loadCameraKind } from '$lib/camera-kind';
	import { hardwareKey, leftIndexFromRoles } from '$lib/camera-roles';
	import { dialogOpen } from '$lib/dialog';
	import MissingPage from '$lib/components/MissingPage.svelte';
	import CloseMissingDialog from '$lib/components/CloseMissingDialog.svelte';
	import ColourCardStep from './ColourCardStep.svelte';
	import LensAfDialog from './LensAfDialog.svelte';
	import { lensAfCameras, lensAfSide, type LensAfSide } from '$lib/lens-af';
	import { ColourCardCheck } from './colour-card-check.svelte';

	let projectId = $derived(Number($page.url.searchParams.get('projectId')) || 0);
	let collectionId = $derived(Number($page.url.searchParams.get('collectionId')) || 0);
	// Set when the operator arrives from Book view's "Recapture image" button
	// (NEH-209) for one record. The page opens that record's retake modal
	// directly, so the operator does not have to find it again in the
	// thumbnail strip.
	let recordId = $derived(Number($page.url.searchParams.get('recordId')) || 0);
	// NEH-351: opened without a volume (the Overview's "Check cameras", or a
	// bare /live-preview), the screen is a set-up view: the previews, "Check
	// cameras" and the camera step work as with a volume, and nothing that
	// captures into a volume is on screen or sent. Every request that names
	// the volume or the project waits on `volumeChosen`.
	let volumeChosen = $derived(projectId > 0 && collectionId > 0);
	// `check=1` opens the camera check on arrival (the Overview's link).
	let checkOnArrival = untrack(() => $page.url.searchParams.get('check') === '1');
	// A successful retake that came from that flow returns to Book view instead
	// of staying on /live-preview. A retake started from a thumbnail on this
	// page does not navigate anywhere.
	let cameFromRecapture = $state(false);

	// NEH-225: a volume opens in the mode of its last record in sequence, read
	// from the first successful read of its records (modeFromRecords); an empty
	// volume, or a last record without a usable capture_mode, opens in
	// two-camera mode. After that first read only the radios and an opened
	// retake (openRecord) set it, so no later read overrides the operator's
	// choice. Another volume clears `modeSet` (leaveVolume).
	let cameraMode = $state<'single' | 'double'>('double');
	let modeSet = $state(false);
	// The arrival's `recordId`, if any, has been opened (or is not among the
	// records): until then the colour card check waits, as the record sets
	// the mode (NEH-340).
	let arrivalSettled = $state(untrack(() => !$page.url.searchParams.get('recordId')));
	function modeFromRecords(list: readonly ApiRecord[]): 'single' | 'double' {
		let last: ApiRecord | undefined;
		for (const r of list) if (!last || (r.sequence ?? 0) >= (last.sequence ?? 0)) last = r;
		return last?.capture_mode === 'single' ? 'single' : 'double';
	}
	function chooseMode(mode: 'single' | 'double') {
		modeSet = true;
		cameraMode = mode;
	}

	// How many roles saves the page has taken in (see applyDevices). Not
	// reactive: nothing renders from it.
	let rolesSaves = 0;
	let controls: CameraControls | undefined = $state();

	// Detected camera devices, reported by `CameraControls` through
	// `onDevicesChange` on mount and after every device-list refresh.
	let devices = $state<CameraDevice[]>([]);

	// Exposure values shown in the viewport's metadata bar; `CameraControls`
	// reports changes to them.
	let shutterSpeed = $state('1.6s');
	let iso = $state('200');
	let aperture = $state('13.0');

	// Per-camera capture rotation (clockwise degrees): 0 | 90 | 180 | 270
	// Default 90° — most digitisation rigs use vertical (portrait) orientation.
	// This default only holds until the device list arrives — onDevicesChange
	// below reseeds it from what the appliance actually remembers (NEH-71).
	let rotateDeg = $state<{ [cam: number]: number }>({ 0: 90, 1: 90 });

	// Which body (hardware_id) the operator manually rotated at each camera
	// index in this session — NOT reactive state: it's bookkeeping consulted
	// (and updated) alongside rotateDeg, never rendered on its own.
	let rotateTouched = new Map<number, string>();

	// Rotations changed while an index has no identified body (no device yet,
	// or one reported under a placeholder id): there is nothing to persist them
	// to, so they are kept here until the first identified body appears at the
	// index. That body takes the change unless it has a saved orientation of
	// its own, which wins (settlePendingRotations). Until then the change stays
	// on screen, so a reseed from an incomplete listing does not undo it.
	let rotatePending = new Map<number, number>();

	// PUTs of the orientation in flight, by camera index: the camera check
	// (NEH-339) holds that camera's "Turn" while one is.
	let orientationPuts = $state<Record<number, number>>({});
	let savingOrientation = $derived(
		Object.fromEntries(Object.entries(orientationPuts).map(([cam, n]) => [cam, n > 0])) as Record<
			number,
			boolean
		>
	);

	// Bodies whose last orientation save failed, by camera index: the
	// hardware_id the failed PUT was sent for. The screen keeps the new
	// orientation, and captures send it, but the stored one is the previous
	// one, so a notice under the viewer says so and offers "Retry". The notice
	// shows only while that body is the one at the index, and the next save
	// for that body that succeeds removes it.
	let orientationFailed = $state<Record<number, string>>({});
	let orientationFailedCams = $derived(
		Object.entries(orientationFailed)
			.map(([cam, hw]) => [Number(cam), hw] as const)
			.filter(([cam, hw]) => devices.find((d) => d.index === cam)?.hardware_id === hw)
			.map(([cam]) => cam)
			.sort((a, b) => a - b)
	);

	// Persists a rotation change to the backend, coalescing quick repeat taps
	// on the same camera into a single in-flight PUT.
	const saveOrientation = createOrientationSaver(
		(i, hw, deg) => {
			orientationPuts = { ...orientationPuts, [i]: (orientationPuts[i] ?? 0) + 1 };
			return camerasApi
				.setOrientation(i, hw, deg)
				.then(
					() => {
						if (orientationFailed[i] === hw) {
							const { [i]: _cleared, ...rest } = orientationFailed;
							orientationFailed = rest;
						}
					},
					(e) => {
						orientationFailed = { ...orientationFailed, [i]: hw };
						throw e;
					}
				)
				.finally(() => {
					orientationPuts = { ...orientationPuts, [i]: (orientationPuts[i] ?? 1) - 1 };
				});
		},
		(i, e) => console.error('[LivePreview] Error saving orientation:', i, e)
	);

	// "Retry" in the notice: sends the orientation on screen again, for the
	// body whose save failed, through the same writer. Nothing turns.
	function retryOrientation(cam: number) {
		const device = devices.find((d) => d.index === cam);
		if (!canSaveRotation(device) || device.hardware_id !== orientationFailed[cam]) return;
		saveOrientation(cam, device.hardware_id, rotateDeg[cam] ?? 0);
	}

	// NEH-389: the cameras a turn left 180° from their role's default.
	let upsideDownCams = $state<number[]>([]);
	function upsideDown(cam: number, deg: number): boolean {
		if (!canSetUp || rolesLeft === null) return false;
		const expected = devices.find((d) => d.index === cam)?.default_orientation;
		if (typeof expected !== 'number') return false;
		return (((deg - expected) % 360) + 360) % 360 === 180;
	}
	function markUpsideDown(cam: number, deg: number) {
		const others = upsideDownCams.filter((c) => c !== cam);
		upsideDownCams = upsideDown(cam, deg) ? [...others, cam] : others;
	}
	let upsideDownShown = $derived(
		upsideDownCams.some((cam) => upsideDown(cam, rotateDeg[cam] ?? 0))
	);
	// A mark goes once its camera is other than 180° off, however it got there.
	$effect(() => {
		const kept = upsideDownCams.filter((cam) => upsideDown(cam, rotateDeg[cam] ?? 0));
		if (kept.length !== upsideDownCams.length) upsideDownCams = kept;
	});

	// The camera's name inside the notice's sentence, from the same facts as
	// the label under its picture (LiveViewport's paneLabel): with the roles
	// confirmed in double mode, the side its page puts it on (the camera at
	// `rolesLeft` photographs the even/verso page, on the right); with them
	// unconfirmed, its number; in single mode, plainly "the camera".
	function orientationCameraName(cam: number): string {
		if (cameraMode === 'single') return $m.lv_camera_in_sentence({ single: true });
		if (rolesLeft !== null)
			return $m.lv_camera_in_sentence({ role: cam === rolesLeft ? 'left' : 'right' });
		return $m.lv_camera_in_sentence({ number: cam + 1 });
	}

	let projectName = $state<string>('');

	// The top bar shows the volume name next to the project. Without it the
	// operator has nothing on screen that says which volume the captures go
	// into, and a wrong volume is discovered only afterwards.
	let collectionName = $state<string>('');

	// Whether the volume has no stem (filename_stem). The backend refuses
	// every capture into such a volume, so the viewport disables capture and
	// links to the volume's form, where an operator gives it one.
	let volumeNeedsStem = $state(false);

	// The list item's notes and action. `listInstruction` is undefined when
	// the lists fail or no list has an item for this volume; the volume's
	// custom_attributes are used then. No band shows until the lists request
	// has answered or failed (0.3.0), so that notes the lists would replace,
	// such as a withdrawn volume's, never show for a moment.
	let listInstruction = $state<Instruction | null | undefined>(undefined);
	let attributesInstruction = $state<Instruction | null>(null);
	let listsSettled = $state(false);
	let instruction = $derived(
		!listsSettled ? null : listInstruction !== undefined ? listInstruction : attributesInstruction
	);
	// The banner's way to a stem: the volume form on the project page, or on
	// Volúmenes while projects are hidden (NEH-313); an operator in Fisqua
	// mode, who cannot give one, gets a note instead (NEH-311).
	let stemTarget = $derived(stemFormTarget($userRole, $unitState, projectId, collectionId));
	let stemFormHref = $derived(stemTarget.href ?? '');
	let stemNote = $derived(stemTarget.note ? $m.pd_fisqua_codes_readonly : '');

	let records = $state<ApiRecord[]>([]);
	let selectedRecordId = $state<number | null>(null);

	// The record open in `ImageViewerModal`; null when the modal is closed.
	let inspectedRecord = $state<ApiRecord | null>(null);
	// Whether this unit can restore freed files, from the volume's offsite state
	// (NEH-380), for the inspected record's image screen. Read when a record is
	// inspected, for the roles the backend gives that state to; unset otherwise.
	let volumeRestorable = $state<{ collectionId: number; restorable: boolean | undefined } | null>(
		null
	);
	$effect(() => {
		const id = collectionId;
		if (!inspectedRecord || !id || !takesPartInWorkflow($userRole)) return;
		if (untrack(() => volumeRestorable?.collectionId) === id) return;
		let alive = true;
		collectionsApi
			.getOffsiteState(id)
			.then((s) => {
				if (alive) volumeRestorable = { collectionId: id, restorable: s.restorable };
			})
			.catch(() => {});
		return () => {
			alive = false;
		};
	});

	let isLoading = $state(false);
	// The first load of the volume's records succeeded, so an empty list
	// means an empty volume.
	let recordsLoaded = $state(false);

	// ---------------------------------------------------------------------------
	// The recapture turn (0.2.0)
	// ---------------------------------------------------------------------------
	// Null until it arrives, and when it cannot be loaded: then nothing is
	// blocked here, and the backend still refuses what the turn forbids.
	let retakeSummary = $state<RetakeSummary | null>(null);
	// The items of the stored lists, newest list first, so that the block
	// names the volume Cola puts first.
	let queueItems = $state<QueueItem[]>([]);
	// An admin chose to capture anyway; the operator started the volume.
	let turnOverride = $state(false);
	let unlockDismissed = $state(false);

	let isAdmin = $derived(canOverrideRecaptureTurn($userRole));
	let isEmptyVolume = $derived(collectionId > 0 && recordsLoaded && records.length === 0);
	let turnState = $derived(
		retakeSummary && retakeSummary.pendingRecords > 0 ? retakeSummary.turn.state : 'free'
	);
	let blocked = $derived(isEmptyVolume && turnState === 'recaptures' && !turnOverride);
	let unlockShown = $derived(isEmptyVolume && turnState === 'new' && !unlockDismissed);
	let blockNext = $derived(preferredRetakeVolume(retakeSummary, queueItems));

	// Resolves whether a summary of the contract's shape is on screen from a
	// read started no earlier than this call. A failed read keeps the last one
	// for the turn's panels; the guide does not go on from it
	// (afterGuidedRetake). Of overlapping reads only the newest is assigned
	// (newestOnly, NEH-317), so an older answer never replaces a newer one.
	const readSummary = newestOnly(
		() => recordsApi.toRetakeSummary(),
		(raw) => {
			const summary = readRetakeSummary(raw);
			if (summary) retakeSummary = summary;
			return summary !== null;
		},
		(e) => console.error('[LivePreview] Error loading the recapture summary:', e)
	);
	// The testing account (NEH-391) takes no part in the recapture turn: it
	// never reads the summary, so the block panel, the unlock band and the
	// guide never appear for it.
	async function loadRetakeSummary(): Promise<boolean> {
		if (!takesPartInWorkflow($userRole) || !volumeChosen) return false;
		return (await readSummary()).ok;
	}

	// The guided retake. `order` holds the volume's records to retake, by
	// sequence from the one the guide opened on; "Saltar por ahora" moves a
	// record to its back, so skipped records come back last, in the order they
	// were skipped. `retaken` counts the retakes done in the guide, and
	// `total` is the most records the guide has known to do. Null outside it.
	//
	// What is still to retake is the backend's pending: rejected, or captured
	// with a current image that still carries its rejection (prepared for
	// retake), which the records do not show. It comes from the volume's
	// `pendingRecordIds` in the summary, read again after every retake; the
	// guide goes on only from a round in which it was read.
	let guide = $state<{ order: number[]; retaken: number; total: number } | null>(null);
	// Set when nothing is left to retake: whether the turn is now `new`, and
	// another volume with retakes to go on with.
	let guideEnd = $state<{ turnNew: boolean; other: RetakeSummaryVolume | null } | null>(null);
	// The records or the summary could not be read again after a retake: the
	// guide waits, with the error and a retry, and opens nothing until both are.
	let guidePaused = $state(false);
	let guideRetrying = $state(false);
	// The folios the next record's rejection names, for the guide's footer.
	let guideNextFolios = $state<string | null>(null);

	function volumeEntry(): RetakeSummaryVolume | null {
		return retakeSummary?.volumes.find((v) => v.collectionId === collectionId) ?? null;
	}

	// The volume's pending records, from the summary; none when the summary
	// does not list the volume.
	let pendingIds = $derived(volumeEntry()?.pendingRecordIds ?? []);

	function isPending(id: number): boolean {
		return pendingIds.includes(id) && records.some((r) => r.id === id);
	}

	// The most records the guide has known it must retake.
	function updateGuideTotal() {
		if (!guide) return;
		guide.total = Math.max(guide.total, guide.retaken + pendingIds.length);
	}

	let guideDone = $derived(guide ? guide.retaken : 0);
	// k of "Recaptura k de N": the retakes done so far, plus the open one.
	let guidePosition = $derived(guide ? Math.min(guide.retaken + 1, guide.total) : 0);

	function openRecord(record: ApiRecord) {
		// A new record in the modal: no after-panel of the one before.
		filled = null;
		showAnotherError(null);
		refreshFailed = false;
		refreshing = false;
		chooseMode(record.capture_mode === 'dual' ? 'double' : 'single');
		selectedRecordId = record.id;
		inspectedRecord = record;
	}

	// Opens the next record to retake in the order. The end panel shows only
	// when the summary lists nothing pending for the volume; a pending record
	// the order lacks joins its back. The open modal stays up until one of the
	// two replaces it, so that capture stays blocked in between.
	async function advanceGuide() {
		if (!guide) return;
		const pending = pendingIds.filter((id) => records.some((r) => r.id === id));
		if (pending.length > 0) {
			const missing = pending.filter((id) => !guide!.order.includes(id));
			if (missing.length > 0) guide.order = [...guide.order, ...missing];
			updateGuideTotal();
			const nextId = guideNextId(guide.order, isPending);
			const next = nextId === null ? undefined : records.find((r) => r.id === nextId);
			if (next) openRecord(next);
			return;
		}
		guideEnd = {
			turnNew: retakeSummary?.turn.state === 'new',
			other: retakeSummary?.volumes.find((v) => v.collectionId !== collectionId) ?? null
		};
		inspectedRecord = null;
		guide = null;
	}

	// After a successful retake in the guide: read the records and the
	// summary again, then go on. If either read fails the guide pauses, and
	// goes on only after a round in which both were read, so that it never
	// takes the summary from before the retake (and its first pending record)
	// as current.
	async function afterGuidedRetake() {
		if (!guide) return;
		guide.retaken += 1;
		const at = visit;
		const [loaded, summarised] = await Promise.all([loadRecords(), loadRetakeSummary()]);
		// Another volume meanwhile: the answer is the old visit's (NEH-440).
		if (visit !== at) return;
		if (!loaded || !summarised) {
			guidePaused = true;
			inspectedRecord = null;
			return;
		}
		await advanceGuide();
	}

	async function retryGuide() {
		if (guideRetrying) return;
		guideRetrying = true;
		const at = visit;
		try {
			const [loaded, summarised] = await Promise.all([loadRecords(), loadRetakeSummary()]);
			if (visit !== at || !loaded || !summarised) return;
			guidePaused = false;
			await advanceGuide();
		} finally {
			guideRetrying = false;
		}
	}

	function skipGuided() {
		if (!guide || !inspectedRecord || filled || anotherBusy || leaving) return;
		guide.order = deferToBack(guide.order, inspectedRecord.id);
		advanceGuide();
	}

	function closeInspected() {
		if (anotherBusy || leaving) return;
		// Out of the after-panel: on as "That was the last one" goes.
		if (filled) {
			continueAfterCapture();
			return;
		}
		inspectedRecord = null;
		guide = null;
	}

	// ---------------------------------------------------------------------------
	// Capturing into a placeholder (NEH-317)
	// ---------------------------------------------------------------------------
	// Set once the placeholder open in the modal is filled: which placeholder,
	// and the record filled last, after which "Capture another here" inserts
	// the next one.
	let filled = $state<{ holeId: number; lastId: number } | null>(null);
	let anotherBusy = $state(false);
	let anotherError = $state<string | null>(null);
	// The error anotherError shows; set together through showAnotherError, so
	// that a capture found stored later removes its own message only (NEH-401).
	let anotherErrorFrom: unknown = null;
	function showAnotherError(message: string | null, from: unknown = null) {
		anotherError = message;
		anotherErrorFrom = from;
	}
	let closingPlaceholder = $state(false);
	// The records could not be read again after a fill or an insertion: the
	// panel cannot say where the next opening goes, so "Capture another here"
	// waits for a successful retry. The record filled last is kept.
	let refreshFailed = $state(false);
	let refreshing = $state(false);

	// Each refresh belongs to the fill it started from (`filled`): if the
	// operator has moved on meanwhile, its result is dropped, so a slow read
	// never marks the next placeholder's panel as stale.
	async function refreshAfterFill() {
		const from = filled;
		const ok = await loadRecords();
		if (filled === from) refreshFailed = !ok;
	}

	async function retryRefresh() {
		if (refreshing) return;
		const from = filled;
		refreshing = true;
		try {
			await refreshAfterFill();
		} finally {
			if (filled === from) refreshing = false;
		}
	}

	// Shared with LiveViewport (bound): whether camera 1 takes the left page.
	let swapped = $state(false);
	// Counts the captures made here rather than in LiveViewport (retakes and
	// placeholders). LiveViewport clears the last capture it shows on each, as
	// such a capture may have superseded it (NEH-334).
	let pageCaptures = $state(0);
	// True while one of the captures made here is in flight, so LiveViewport
	// asks the cameras for no preview frame meanwhile (NEH-334).
	let pageCapturing = $state(false);
	// NEH-381: the one gate for starting a capture, held while any capture of
	// the screen is in flight or being checked; `captureBusy` mirrors it for
	// what the screen disables.
	let captureBusy = $state(false);
	// What the screen knows the server holds, for the volume on screen; the
	// gate starts no capture until it holds a successful read (`baselineReady`
	// mirrors that, for what the screen disables).
	const known = createKnownRecords();
	let baselineReady = $state(false);
	// A read of the records failed before any had succeeded for this volume.
	let recordsUnread = $state(false);
	const captureGate = createCaptureGate(
		(busy) => (captureBusy = busy),
		() => known.ready
	);
	// Capture controls are usable only with the gate free and the baseline read.
	let captureLocked = $derived(captureBusy || !baselineReady);

	// Colour card shots (NEH-340). Whether the volume is a testing volume,
	// once the volume has been read (or its read failed): until then, the
	// check holds.
	let collectionKnown = $state(false);
	let collectionTesting = $state(false);
	// Set by the step while it is mounted: a shot in flight (LiveViewport asks
	// for no preview frame), and any of its requests in flight. The page
	// clears both whenever the step is removed, for any reason.
	let colourCardShooting = $state(false);
	let colourCardStepBusy = $state(false);
	// The step's requests take the capture gate through this, so that the
	// step's own hold does not count as the gate being held by a capture.
	let stepHoldsGate = $state(false);
	const stepGate: CaptureGate = {
		isBusy: () => captureGate.isBusy(),
		serial: () => captureGate.serial(),
		acquire(kind) {
			const release = captureGate.acquire(kind);
			if (!release) return null;
			stepHoldsGate = true;
			return () => {
				stepHoldsGate = false;
				release();
			};
		}
	};
	// Whether the volume can be asked at all, the unit's setting aside; and
	// with the setting as last read (each read reads it afresh first).
	let colourCardEligible = $derived(
		volumeChosen &&
			takesPartInWorkflow($userRole) &&
			!(collectionKnown && (collectionTesting || volumeNeedsStem))
	);
	// The unit's setting as the store holds it now (on while not known).
	let colourCardSettingOn = $derived($unitState?.colourCardShots !== false);
	let colourCardAsks = $derived(colourCardEligible && colourCardSettingOn);
	// The rule (colour-card-check.svelte.ts owns `need`, the verdict of the
	// latest stamped evidence, and `firstPending`, the first check of the
	// visit within its bound):
	// - capture is held while the volume is eligible and either the first
	//   check is pending, or the setting is on and `need` is true; a capture
	//   in flight finishes as usual;
	// - the step is shown while the volume is eligible, the camera set-up
	//   needs nothing, and either the setting is on with `need` true and the
	//   capture gate free (the step's own hold of it aside), or the step has
	//   a request in flight;
	// - the setting seen off, in the store, from anyone's read, is evidence
	//   of "not needed" stamped then; seen on again, a read is requested;
	// - a read may start only while every input below allows it, and the
	//   one effect after it is the only thing that tells the check so.
	const colourCard = new ColourCardCheck({
		collectionId: () => collectionId,
		asks: () => colourCardAsks && collectionKnown
	});
	let pageCheckController: AbortController | null = null;
	let cancelSlow: (() => void) | null = null;
	// The background asks for captures of this screen whose outcome is
	// unknown (NEH-401), LiveViewport's included: stopped when the screen goes
	// or the volume changes.
	const reconciler = createReconciler();
	// Whether the notice in the shared camera status is this page's.
	let ownsNotice = false;
	function notice(value: CaptureNotice | null) {
		ownsNotice = value !== null;
		cameraStatus.reportNotice(value);
	}
	let destroyed = false;
	// The visit of the volume on screen: up on every change of volume and when the screen goes.
	let visit = 0;
	const visitNow = () => visit;
	// What handleRetake throws for an attempt of an earlier visit: nothing is shown for it.
	class AttemptEnded extends Error {
		constructor() {
			super('');
			this.name = 'AttemptEnded';
		}
	}
	// The open "Capture anyway" question, with how its answer is handed back.
	// Raw, so that the object held is the one asked (answerLensAf compares it).
	let lensAf = $state.raw<{ side: LensAfSide; resolve: (anyway: boolean) => void } | null>(null);
	// Asks whether to capture anyway after a 409 lens_on_af, for the attempt
	// of visit `at`; resolves false, without a dialog, for any other error and
	// for an attempt of an earlier visit, and false on "Cancel" and when a
	// change of visit closed the dialog first (closeLensAf).
	function askCaptureAnyway(error: unknown, single: boolean, at: number): Promise<boolean> {
		const cameras = lensAfCameras(error);
		if (!cameras || destroyed || visit !== at) return Promise.resolve(false);
		closeLensAf();
		return new Promise((resolve) => {
			const asked = {
				side: lensAfSide(cameras, leftCameraIndex, single),
				resolve: (anyway: boolean) =>
					resolve(anyway && lensAf === asked && !destroyed && visit === at)
			};
			lensAf = asked;
		});
	}
	// The dialog's own answer, for the dialog open now.
	function answerLensAf(anyway: boolean) {
		const open = lensAf;
		open?.resolve(anyway);
		if (lensAf === open) lensAf = null;
	}
	// Answers the open dialog "no" and closes it: another volume, the screen going.
	function closeLensAf() {
		const open = lensAf;
		lensAf = null;
		open?.resolve(false);
	}
	// The session check on arrival (stores/session.ts), stopped when the screen goes.
	const sessionCheck = new AbortController();
	onDestroy(() => {
		destroyed = true;
		visit++;
		closeLensAf();
		sessionCheck.abort();
		pageCheckController?.abort();
		cancelSlow?.();
		reconciler.stopAll();
		colourCard.destroy();
		if (ownsNotice) cameraStatus.reportNotice(null);
	});
	let seenCollectionId = untrack(() => collectionId);
	$effect(() => {
		const id = collectionId;
		if (id === seenCollectionId) return;
		seenCollectionId = id;
		untrack(() => {
			visit++;
			closeLensAf();
			pageCheckController?.abort();
			cancelSlow?.();
			reconciler.stopAll();
			if (ownsNotice) notice(null);
			leaveVolume();
		});
	});

	// Another volume on the same screen: every piece of state that names a
	// record, an image or a capture target of the old volume is cleared before
	// any control is usable again, and the new volume's records are read;
	// until that read succeeds the gate starts no capture.
	function leaveVolume() {
		known.reset();
		modeSet = false;
		baselineReady = false;
		recordsUnread = false;
		records = [];
		recordsLoaded = false;
		selectedRecordId = null;
		inspectedRecord = null;
		cameFromRecapture = false;
		guide = null;
		guideEnd = null;
		guidePaused = false;
		guideNextFolios = null;
		filled = null;
		showAnotherError(null);
		closingPlaceholder = false;
		refreshFailed = false;
		refreshing = false;
		leaving = false;
		setLastRecord(null);
		colourCard.reset();
		if (volumeChosen) void loadRecords();
	}
	let leftCameraIndex = $derived(swapped ? 1 : 0);

	// NEH-388: the record captured or retaken last on this screen, in this
	// volume, and the ids of its current images as the capture answer (or,
	// without them, the first read after it) gave them, sorted. Not reactive.
	let lastRecordId = $state<number | null>(null);
	let lastImageIds: number[] | null = null;
	function setLastRecord(id: number | null, imageIds?: readonly number[] | null) {
		lastRecordId = id;
		lastImageIds = id !== null && imageIds ? [...imageIds].sort((a, b) => a - b) : null;
	}
	function currentImageIds(record: ApiRecord): number[] {
		return (record.images ?? []).map((img) => img.id).sort((a, b) => a - b);
	}
	// The statuses in which the backend accepts a retake (cameras.py).
	const RETAKE_STATUSES = ['captured', 'rejected'];
	function retakeable(record: ApiRecord | undefined): record is ApiRecord {
		if (!record || !RETAKE_STATUSES.includes(record.status) || isOpenPlaceholder(record))
			return false;
		// The backend refuses a retake in the other mode (lv_err_retake_mode).
		return (record.capture_mode === 'dual') === (cameraMode === 'double');
	}
	let lastRecord = $derived.by(() => {
		const record = lastRecordId === null ? undefined : records.find((r) => r.id === lastRecordId);
		return retakeable(record) ? record : null;
	});

	// The record named by Confirm changed on another screen, or the records
	// could not be read again to tell (retakeLastRecord).
	class LastRecordChanged extends Error {}
	class LastRecordUnread extends Error {}

	// "Retake the last opening": the image window's retake, from the viewport.
	// With the gate held, the volume's records are read again first, and the
	// retake is sent only when the record is still listed and retakeable, and
	// holds the same current images as when this screen captured it; with no
	// ids known then (an answer without them, and no read since), that read
	// gives them. The retake names those images (`expected_image_ids`), and the
	// backend refuses it with 409 record_changed when another screen has
	// retaken the record meanwhile. Changed either way, nothing is sent or
	// stored and the button goes. Every write to the viewport's banner is made
	// after the last await before it, and only while mayReport says so.
	async function retakeLastRecord() {
		const record = lastRecord;
		if (!record) return;
		const kept = lastImageIds;
		const single = record.capture_mode !== 'dual';
		// The capture's number once the gate let it in; before that, the
		// number of the latest capture, for a refusal made before the gate.
		let ticket = captureGate.serial();
		let sending = false;
		let expected: number[] | undefined;
		// The attempt is this visit's: its reports apply only while it lasts.
		const at = visit;
		const current = () => !destroyed && visit === at;
		const precheck = async () => {
			sending = true;
			ticket = captureGate.serial();
			if (!(await loadRecords())) throw new LastRecordUnread();
			const fresh = records.find((r) => r.id === record.id);
			if (!retakeable(fresh)) throw new LastRecordChanged();
			const now = currentImageIds(fresh);
			if (kept !== null && now.join(',') !== kept.join(',')) throw new LastRecordChanged();
			expected = now;
		};
		try {
			await handleRetake(record, true, precheck, () => expected);
			// The gate refused it (held meanwhile): nothing happened to report.
			if (sending && mayReport(captureGate, ticket, current)) cameraStatus.reportSuccess();
		} catch (error) {
			// An attempt of an earlier visit: nothing to report.
			if (error instanceof AttemptEnded) return;
			if (error instanceof LastRecordChanged || isRecordChanged(error)) {
				if (lastRecordId === record.id) setLastRecord(null);
				if (isRecordChanged(error)) await loadRecords();
				if (mayReport(captureGate, ticket, current))
					cameraStatus.reportFailure($m.lv_retake_last_changed(single));
			} else if (error instanceof LastRecordUnread) {
				if (mayReport(captureGate, ticket, current))
					cameraStatus.reportFailure($m.lv_records_unread);
			} else if (mayReport(captureGate, ticket, current)) {
				const unknown = unknownOutcomeOf(error);
				cameraStatus.reportFailure(error instanceof Error ? error.message : String(error), unknown);
				unknown?.whenFound(() => cameraStatus.clearFailure(unknown));
			}
		}
	}

	// ---------------------------------------------------------------------------
	// The focus check (NEH-339)
	// ---------------------------------------------------------------------------
	// Set once the capabilities report DSLR settings; only then is there a
	// "Refocus" button and an automatic check.
	let dslrUnit = $state(false);
	let refocusOpen = $state(false);
	// The camera check (NEH-339), opened from the top bar.
	let cameraCheckOpen = $state(false);
	// True while LiveViewport's own capture is in flight (bound from it).
	let viewportCapturing = $state(false);

	// ---------------------------------------------------------------------------
	// Which camera is which (NEH-343)
	// ---------------------------------------------------------------------------
	// The last answer from GET /cameras/setup; null until one arrives.
	let cameraSetup = $state<CameraSetup | null>(null);
	let setupNeeded = $derived(cameraSetup?.needs_setup === true);
	// The first read of the set-up has settled, answered or failed. Until it
	// has, capture is held as while set-up is needed, with nothing on screen.
	let setupAnswered = $state(false);
	let captureHeld = $derived(setupNeeded || !setupAnswered);
	// Saving which camera is which, orientation, focus, zoom and the camera
	// settings: not for the testing account (NEH-391). When the cameras need
	// set-up it cannot give, a note blocks the screen in place of the step.
	let canSetUp = $derived(canSaveCameraSetup($userRole));
	let setupBlocked = $derived(setupNeeded && !canSetUp);
	// "Change which camera is which", from the camera check.
	let whichByHand = $state(false);
	// The bodies of the last device listing, to ask again when they change.
	let lastHardwareKey: string | null = null;

	// Colour card shots (NEH-340): when the check may read, and what is held
	// and shown (the rule is stated where `colourCard` is created).
	let colourCardMayRead = $derived(
		colourCardEligible &&
			collectionKnown &&
			modeSet &&
			arrivalSettled &&
			!recordsUnread &&
			setupAnswered &&
			!setupNeeded &&
			!whichByHand &&
			!cameraCheckOpen &&
			!captureBusy
	);
	$effect(() => {
		const may = colourCardMayRead;
		untrack(() => colourCard.update(may));
	});
	let colourCardHeld = $derived(
		colourCardEligible && (colourCard.firstPending || (colourCardSettingOn && colourCard.need))
	);
	let colourCardShown = $derived(
		volumeChosen &&
			colourCardEligible &&
			!setupNeeded &&
			((colourCardSettingOn && colourCard.need && (!captureBusy || stepHoldsGate)) ||
				colourCardStepBusy)
	);
	// The setting as the store holds it: off clears the verdict, on asks again.
	let settingSeen: boolean | null = null;
	$effect(() => {
		const on = colourCardSettingOn;
		untrack(() => {
			if (settingSeen !== null && on !== settingSeen) {
				if (on) colourCard.request();
				else colourCard.evidence({ at: colourCard.stamp(), need: false });
			}
			settingSeen = on;
		});
	});
	$effect(() => {
		if (colourCardShown) return;
		untrack(() => {
			colourCardShooting = false;
			colourCardStepBusy = false;
		});
	});

	const readSetup = newestOnly(
		() => camerasApi.getSetup(),
		(setup) => {
			cameraSetup = setup;
			return true;
		},
		(e) => console.error('[LivePreview] Error reading the camera set-up:', e)
	);
	// Resolves once the newest set-up request outstanding has settled,
	// answered or failed (newestOnly makes a caller whose own request was
	// discarded wait for that one), so only then does the first hold end. A
	// failed request that a newer one has overtaken ends nothing. Capture must
	// not depend on the health of this route: the newest failing ends the
	// hold too.
	async function checkSetup(): Promise<void> {
		await readSetup();
		setupAnswered = true;
	}

	// The left camera the saved roles decide; null when they decide nothing.
	// The roles come from the set-up alone (its confirmed pair); `devices`
	// only says at which index each body is. They order the pair in either
	// mode: in single-camera mode LiveViewport shows and captures camera 0
	// whatever `swapped` says, while the pair views and captures the page
	// makes there (the camera check, the focus check, a placeholder missing
	// both pages) still read leftCameraIndex.
	let rolesLeft = $derived(leftIndexFromRoles(devices, cameraSetup));
	// The only place `swapped` follows the roles. The manual control is
	// hidden meanwhile, so nothing else writes it.
	$effect(() => {
		if (rolesLeft !== null) swapped = rolesLeft === 1;
	});

	// The roles were saved: back to where the operator was. The save's
	// set-up supersedes every read started before it, so a read still pending
	// cannot put the set-up from before the save back on screen. The answer's
	// device rows go through applyDevices like a listing: a body with no saved
	// orientation takes the default of its new role, and a rotation turned by
	// hand in this session stays.
	function rolesSaved(answer: CameraRolesResponse) {
		readSetup.supersede();
		rolesSaves += 1;
		void controls?.refreshDevices();
		if (Array.isArray(answer?.devices) && answer.devices.length > 0) applyDevices(answer.devices);
		cameraSetup = answer.setup;
		setupAnswered = true;
		whichByHand = false;
	}
	// Set once the first load has settled (records, volume, recapture summary,
	// and the retake modal of a `recordId`), so the check never opens before
	// the screen knows whether something else is on it.
	let screenSettled = $state(false);
	// Something that must be dealt with first: any open dialog, wherever it
	// comes from (the registry in src/lib/dialog.ts, which every dialog joins
	// through `dismissible` or `trapFocus`), the recapture-turn block panel,
	// the guide's pause or end panel; or a capture in flight. The check waits
	// until none shows.
	let focusCheckWaits = $derived(
		!screenSettled ||
			$dialogOpen ||
			blocked ||
			guidePaused ||
			guideEnd !== null ||
			viewportCapturing ||
			pageCapturing ||
			captureBusy ||
			cameraCheckOpen
	);

	function askForFocusIfDue() {
		if (!dslrUnit || refocusOpen || focusCheckWaits) return;
		if (focusCheckNeeded(authStore.getUser()?.id, Date.now())) refocusOpen = true;
	}

	function noteFocusActivity() {
		recordFocusActivity(authStore.getUser()?.id, Date.now());
	}

	// Completed or skipped, the check counts as done for the next 15 minutes.
	function closeRefocus() {
		refocusOpen = false;
		noteFocusActivity();
		colourCard.request();
	}

	// On the first settle, once the capabilities report DSLR settings, and
	// whenever what it waits for has gone (the last dialog closing included),
	// the check opens if it is still due. It asks after the update has been
	// applied, so that a dialog mounted in the same update has registered.
	$effect(() => {
		if (!dslrUnit || focusCheckWaits) return;
		void tick().then(() => untrack(askForFocusIfDue));
	});

	onMount(() => {
		const onVisibility = () => {
			if (document.visibilityState === 'visible') {
				askForFocusIfDue();
				void checkSetup();
				colourCard.request();
			}
		};
		document.addEventListener('visibilitychange', onVisibility);
		// The first answer ends the capture hold, whether the devices load or not.
		void checkSetup();
		return () => document.removeEventListener('visibilitychange', onVisibility);
	});

	// Left, right, then images without a role.
	function sideOrder(role?: string | null): number {
		return role === 'left' ? 0 : role === 'right' ? 1 : 2;
	}

	function isOpenPlaceholder(record: ApiRecord): boolean {
		return record.missing_side === 'both' && !record.closed_reason;
	}

	// The volume's records in their order, for the neighbours of a placeholder.
	let ordered = $derived(
		[...records].sort((a, b) => (a.sequence ?? Infinity) - (b.sequence ?? Infinity) || a.id - b.id)
	);
	// The slot the panel describes: around the placeholder, or, once it is
	// filled, right after the record filled last.
	let neighbours = $derived.by(() => {
		if (filled) {
			const last = filled.lastId;
			const i = ordered.findIndex((r) => r.id === last);
			return {
				prev: i >= 0 ? ordered[i] : null,
				next: i >= 0 && i < ordered.length - 1 ? ordered[i + 1] : null
			};
		}
		const cur = inspectedRecord;
		const i = cur ? ordered.findIndex((r) => r.id === cur.id) : -1;
		return {
			prev: i > 0 ? ordered[i - 1] : null,
			next: i >= 0 && i < ordered.length - 1 ? ordered[i + 1] : null
		};
	});
	// The sequence of the record the opening goes after.
	let afterSequence = $derived(
		neighbours.prev?.sequence ?? Math.max(0, (inspectedRecord?.sequence ?? 1) - 1)
	);

	// Set while the screen goes on from a record (continueAfterCapture): the
	// modal stays locked, and a filled placeholder keeps its after-panel with
	// no Capture, until the guide has opened the next record, paused or ended,
	// or the page has left.
	let leaving = $state(false);

	// After a retake, or once a placeholder is done with: the guide's next
	// record, or back where the operator came from, or the records again.
	async function continueAfterCapture() {
		if (leaving) return;
		leaving = true;
		// What it clears after its awaits is this visit's only (NEH-440): another
		// volume meanwhile has cleared it already, and its new state stays.
		const at = visit;
		try {
			if (guide) {
				await afterGuidedRetake();
				return;
			}

			// The modal stays mounted, and so locked, until the screen has moved
			// on: while it is open LiveViewport takes no capture (otherModalOpen).
			// Coming from "Recapture image" in Book view (NEH-209), go back there
			// instead of staying on /live-preview: the retake is finished, and the
			// operator sees the result right where they asked for it. A retake
			// started from a thumbnail on this page does not navigate anywhere.
			// A navigation that fails falls back to reading the records and the
			// summary in place: the capture itself succeeded.
			try {
				if (cameFromRecapture && projectId && collectionId) {
					try {
						await goto(`/dashboard/projects/${projectId}/collections/${collectionId}`);
						return;
					} catch (error) {
						console.error('[LivePreview] Error going back to the volume:', error);
					}
				}
				await Promise.all([loadRecords(), loadRetakeSummary()]);
			} finally {
				if (visit === at) inspectedRecord = null;
			}
		} finally {
			// Released whatever happened, a failed reload included.
			if (visit === at) {
				leaving = false;
				filled = null;
				showAnotherError(null);
				refreshFailed = false;
				refreshing = false;
			}
		}
	}

	// Another opening is missing at the same place: a dual capture inserted
	// right after the record just filled, which the next one follows in turn.
	async function captureAnother() {
		const start = filled;
		if (!start || anotherBusy || leaving || refreshFailed || refreshing || captureLocked) return;
		if (volumeNeedsStem) {
			showAnotherError($m.lv_needs_stem);
			return;
		}
		if (captureHeld) {
			showAnotherError($m.camwhich_needed);
			return;
		}
		if (colourCardHeld) {
			showAnotherError($m.cc_needed);
			return;
		}
		anotherBusy = true;
		showAnotherError(null);
		try {
			await captureAnotherOnce(start, false, visit);
		} finally {
			anotherBusy = false;
		}
	}

	// One request of "Capture another here", for the attempt of visit `at`;
	// `allowLensAf` is "Capture anyway"'s.
	async function captureAnotherOnce(
		start: NonNullable<typeof filled>,
		allowLensAf: boolean,
		at: number
	) {
		let anyway = false;
		try {
			// The same fields as LiveViewport's capture, inserted after the record filled last.
			const sent = await pageCapture(
				null,
				[start.lastId],
				'another',
				false,
				(clientCaptureId) =>
					camerasApi.captureDual({
						client_capture_id: clientCaptureId,
						project_name: projectName,
						collection_id: collectionId ?? undefined,
						record_title: defaultRecordTitle(),
						afterRecordId: start.lastId,
						left_camera_index: leftCameraIndex,
						rotate_deg_cam0: rotateDeg[0] ?? 0,
						rotate_deg_cam1: rotateDeg[1] ?? 0,
						...(allowLensAf ? { allow_lens_af: true } : {})
					}),
				{
					stored: async (result) => {
						const recordId = result.record_id;
						pageCaptures += 1;
						noteFocusActivity();
						// Only if the panel is still where the capture started: the
						// next insertion goes after the record just stored.
						if (recordId != null && filled === start) {
							filled = { holeId: start.holeId, lastId: recordId };
							await refreshAfterFill();
						}
					},
					// The panel stays where it is.
					next: async () => {}
				}
			);
			if (sent === null) return;
			if (!sent.result.success) throw new CaptureFailed(sent.result.error);
		} catch (error) {
			console.error('[LivePreview] Error capturing another opening:', error);
			anyway = !allowLensAf && (await askCaptureAnyway(error, false, at));
			// An attempt of an earlier visit ends silently.
			if (visit !== at) return;
			if (!anyway) {
				rereadAfterRefusal(error);
				showAnotherError(captureErrorText(error, $m, $userRole, false, leftCameraIndex), error);
				unknownOutcomeOf(error)?.whenFound(() => {
					if (anotherErrorFrom === error) showAnotherError(null);
				});
			}
		}
		if (anyway) await captureAnotherOnce(start, true, at);
	}

	function handlePlaceholderClosed() {
		closingPlaceholder = false;
		continueAfterCapture();
	}

	$effect(() => {
		const g = guide;
		const current = inspectedRecord;
		guideNextFolios = null;
		if (!g || !current) return;
		const nextId = guideNextId(g.order, isPending, current.id);
		if (nextId === null) return;
		let stale = false;
		recordsApi
			.listRejections(nextId)
			.then((list) => {
				if (!stale) guideNextFolios = folioHint(list[0]?.comment);
			})
			.catch((e) => console.error('[LivePreview] Error loading the next rejection:', e));
		return () => {
			stale = true;
		};
	});

	// How many of the next records to retake have their thumbnails loaded ahead.
	const PRELOAD_NEXT = 2;
	// Thumbnail URLs already asked for, so that a record is not loaded twice.
	const preloadedThumbs = new Set<string>();

	$effect(() => {
		const g = guide;
		const current = inspectedRecord;
		if (!g || !current) return;
		const nextIds = g.order
			.filter((id) => id !== current.id && isPending(id))
			.slice(0, PRELOAD_NEXT);
		for (const id of nextIds) {
			for (const img of records.find((r) => r.id === id)?.images ?? []) {
				const url = recordsApi.getImageThumbnailUrl(img.id);
				if (preloadedThumbs.has(url)) continue;
				preloadedThumbs.add(url);
				new Image().src = url;
			}
		}
	});

	onMount(async () => {
		ensureUnit();
		// The kind of camera, read again on every visit (NEH-252).
		loadCameraKind();
		// The capture screen is for admin and operator only. A reviewer cannot
		// trigger captures or delete (the backend answers 403 in
		// cameras.py/records.py), and this route sits outside the (dashboard)
		// group, so it checks the session and the role itself (NEH-66). With no
		// saved user the session is asked of the backend (NEH-415); a saved
		// user (savedUser: none after a sign-out in this browser), which
		// requireSession takes as it is, goes on in this same task, so the
		// screen's first reads start at once. The testing account (NEH-391)
		// captures into its own volumes.
		if (!savedUser() && !(await requireSession({ signal: sessionCheck.signal }))) return;
		if (!canCapture(authStore.getUser()?.role)) {
			goto('/dashboard');
			return;
		}

		if (checkOnArrival) openCameraCheck();

		// Not one of `tasks`: nothing waits for the focus check.
		camerasApi
			.getCapabilities()
			.then((caps) => {
				dslrUnit = caps?.dslr_settings === true;
			})
			.catch((e) => console.error('[LivePreview] Error loading camera capabilities:', e));

		const tasks: Promise<void>[] = [];
		// The reads below are this visit's: an answer after another volume applies nothing (NEH-440).
		const at = visit;

		if (volumeChosen) {
			tasks.push(
				projectsApi
					.get(projectId)
					.then((p) => {
						if (visit !== at) return;
						projectName = p.name;
					})
					.catch((e) => console.error('[LivePreview] Error loading project:', e))
			);
		}

		if (volumeChosen) {
			tasks.push(loadRecords().then(() => {}));
			tasks.push(
				collectionsApi
					.get(collectionId)
					.then((c) => {
						if (visit !== at) return;
						collectionName = c.name;
						volumeNeedsStem = needsStem(c);
						collectionTesting = c.testing === true;
						attributesInstruction = captureInstruction(c.custom_attributes);
					})
					.catch((e) => console.error('[LivePreview] Error loading volume:', e))
					.finally(() => (collectionKnown = true))
			);
			// Not one of `tasks`: the band can arrive late, and the retake modal
			// below (NEH-209) must never wait for the lists.
			// The digitisation lists: not for the testing account, whose band
			// reads the volume's own notes.
			if (!takesPartInWorkflow($userRole)) listsSettled = true;
			else
				importsApi
					.lists()
					.then((lists) => {
						listInstruction = instructionForVolume(lists, collectionId);
						queueItems = lists.flatMap((l) => l.items);
					})
					.catch((e) => console.error('[LivePreview] Error loading digitisation lists:', e))
					.finally(() => {
						listsSettled = true;
					});
		}

		// Not one of `tasks` either: the retake modal must not wait for it.
		const summaryLoad = volumeChosen ? loadRetakeSummary() : Promise.resolve(false);

		await Promise.all(tasks);

		// With a `recordId` (NEH-209, Book view's "Recapture image" button), open
		// its retake modal directly and set the camera mode to the record's
		// actual `capture_mode`. Otherwise a dual record with `cameraMode` at
		// 'single' (or the reverse) would trip the backend's mode-mismatch guard
		// in cameras.py.
		if (recordId && visit === at) {
			const target = records.find((r) => r.id === recordId);
			if (target) {
				openRecord(target);
				cameFromRecapture = true;
				arrivalSettled = true;
				// A record the summary lists as pending starts the guide through the
				// volume's others, in the summary's order. Without the summary the
				// modal opens as a single retake.
				const summarised = await summaryLoad;
				if (
					summarised &&
					visit === at &&
					isPending(target.id) &&
					inspectedRecord?.id === target.id
				) {
					const order = guideOrder(
						pendingIds.filter((id) => records.some((r) => r.id === id)),
						target.id
					);
					guide = { order, retaken: 0, total: order.length };
				}
			}
		}
		// An arrival record not among the records sets no mode.
		arrivalSettled = true;
		// The recapture turn decides whether the block panel shows.
		await summaryLoad;
		screenSettled = true;
	});

	// Resolves whether the records on screen come from a read started no
	// earlier than this call. Of overlapping reads (after a capture, a retry,
	// the guide moving on) only the newest is assigned (newestOnly, NEH-317):
	// an older answer is discarded whoever asked for it, so a slow read never
	// puts an older snapshot over a newer one.
	let loadsInFlight = 0;
	// A read is assigned only while the screen is on the volume it was made for.
	const readRecords = newestOnly(
		() => {
			const volume = collectionId;
			return recordsApi.listAll({ collection_id: volume }).then((data) => ({ volume, data }));
		},
		({ volume, data }) => {
			if (volume !== collectionId) return false;
			records = data;
			known.listed(data);
			if (!modeSet) {
				chooseMode(modeFromRecords(data));
			}
			// A last record whose capture answer gave no image ids takes them from here.
			if (lastRecordId !== null && lastImageIds === null) {
				const last = data.find((r) => r.id === lastRecordId);
				if (last) lastImageIds = currentImageIds(last);
			}
			baselineReady = true;
			recordsLoaded = true;
			if (data.length > 0 && !selectedRecordId) {
				selectedRecordId = data[0].id;
			}
			return true;
		},
		(error) => console.error('[LivePreview] Error loading records:', error)
	);
	async function loadRecords(): Promise<boolean> {
		// Without a volume there are no records to read (NEH-351): a list with
		// no collection_id would be every volume's.
		if (!volumeChosen) return false;
		loadsInFlight++;
		isLoading = true;
		try {
			const { ok } = await readRecords();
			// NEH-381: until one read of the volume has succeeded, a failed read
			// says why capture is unavailable, with a retry (recordsUnread).
			if (ok) recordsUnread = false;
			else if (!baselineReady) recordsUnread = true;
			return ok;
		} finally {
			isLoading = --loadsInFlight > 0;
		}
	}

	// The read of the records after a capture whose outcome is unknown, and
	// after the background asks find it (NEH-401). The screen captures only
	// over records it has read since then: a read that fails puts the volume
	// back where it was before its first successful read, with
	// lv_records_unread and its Retry, and the gate starting no capture
	// (known.ready), until a read succeeds.
	async function rereadAfterUnknown(): Promise<boolean> {
		const at = visit;
		const ok = await loadRecords();
		if (!ok && volumeChosen && visit === at) {
			known.reset();
			baselineReady = false;
			recordsUnread = true;
		}
		return ok;
	}

	const viewportCheck = {
		confirmed: (
			recordId: number | null | undefined,
			imageIds: readonly number[] | null | undefined
		) => {
			known.confirmed(recordId);
			if (recordId != null) setLastRecord(recordId, imageIds);
		},
		reread: rereadAfterUnknown
	};

	// Sends a capture made here (a retake, a fill, "Capture another here")
	// through runPageCapture (src/lib/capture-check.ts), which says what it
	// resolves and when it sends nothing. `target` is the record it captures
	// into, null for a new one; `names` are the records the request names
	// (its record_id, its afterRecordId). `send` puts the id it is given in
	// the request as its client_capture_id. `attempt` and `single` name what
	// the operator is told to check when the outcome is unknown.
	// What follows a stored capture comes in two parts, given by the caller:
	// `after.stored`, what is now true (the counters, the cursor, the records
	// read again), and `after.next`, where the screen goes next (a window
	// closed or replaced, the guide moved on, a navigation, the placeholder
	// panel's question). After the request's answer, or the check, both run,
	// in that order, awaited, their errors the caller's. A capture the
	// background asks find later runs `stored` only, after the records are
	// read again, and only while mayReport allows it (after a newer capture
	// the records are read again and nothing else); minutes later the
	// operator decides where to go, and the "capture was saved" notice tells
	// them. Its "could not find out" message goes wherever it still shows:
	// each place that shows it registers how (CaptureOutcomeUnknown.whenFound).
	async function pageCapture(
		target: number | null,
		names: number[],
		attempt: CaptureAttempt,
		single: boolean,
		send: (clientCaptureId: string) => Promise<CaptureResponse>,
		after: {
			stored: (result: CaptureResponse) => Promise<void>;
			next: (result: CaptureResponse) => Promise<void>;
		},
		precheck?: () => Promise<void>
	): Promise<{ result: CaptureResponse } | null> {
		// The attempt is this visit's: what it stores and shows applies only while it lasts.
		const at = visit;
		const stored = async (result: CaptureResponse) => {
			// A capture this volume confirmed is the last one (NEH-388).
			setLastRecord(target ?? result.record_id ?? null, result.image_ids);
			await after.stored(result);
		};
		const sent = await runPageCapture({
			gate: captureGate,
			known,
			target,
			names,
			current: () => !destroyed && visit === at,
			send,
			lookup: (id) => camerasApi.captureRequest(id),
			notice,
			onCapturing: (capturing) => (pageCapturing = capturing),
			onCheck: (controller) => (pageCheckController = controller),
			onSlowTimer: (cancel) => (cancelSlow = cancel),
			precheck,
			attempt,
			single,
			reread: rereadAfterUnknown,
			reconciler,
			onReconciled: (answer, may) => {
				void (async () => {
					await rereadAfterUnknown();
					if (!may()) return;
					await stored(answer);
					// The notice takes the banner's place: not over a failure written since.
					if (may() && !$cameraStatus.captureError) notice('found');
				})().catch((error) =>
					console.error('[LivePreview] Error completing a capture found later:', error)
				);
			}
		});
		if (sent && sent.result.success && visit === at) {
			await stored(sent.result);
			if (visit === at) await after.next(sent.result);
		}
		return sent;
	}

	// The line the modal shows about the capture in progress.
	function noticeText(notice: 'still_working' | 'maybe_saved' | 'found' | null): string | null {
		if (notice === 'still_working') return $m.lv_capture_still_working;
		if (notice === 'maybe_saved') return $m.lv_capture_maybe_saved;
		if (notice === 'found') return $m.lv_capture_found;
		return null;
	}

	// Captures are reviewed in the volume view.
	function handleGoToReview() {
		goto(`/dashboard/projects/${projectId}/collections/${collectionId}`);
	}

	// "Check cameras" in the top bar, and `check=1` on arrival.
	function openCameraCheck() {
		if (viewportCapturing || pageCapturing || captureBusy) return;
		cameraCheckOpen = true;
		void checkSetup();
	}

	async function handleCaptureDone() {
		noteFocusActivity();
		await loadRecords();
	}

	function handleBack() {
		if (projectId && collectionId) {
			goto(`/dashboard/projects/${projectId}/collections/${collectionId}`);
		} else {
			goto('/');
		}
	}

	// A capture refused because the unit was not ready for it (NEH-427,
	// NEH-425): the camera set-up is read as on loading, so WhichCamera opens,
	// or the colour card state is asked for again, so ColourCardStep opens. A
	// camera list the backend could not read is read again by nothing here.
	function rereadAfterRefusal(error: unknown) {
		const reread = refusalReread(error);
		if (reread === 'camera_setup') void checkSetup();
		else if (reread === 'colour_card') colourCard.request();
	}

	// Reads the volume again after a capture 409, and records whether it has
	// no stem. Resolves true when that is why the backend refused. The turn is
	// read again too, as a 409 may be the recapture turn's.
	// An answer after another volume sets nothing and resolves false (NEH-440).
	async function recheckStem(): Promise<boolean> {
		if (!volumeChosen) return false;
		const at = visit;
		loadRetakeSummary();
		try {
			const c = await collectionsApi.get(collectionId);
			if (visit !== at) return false;
			volumeNeedsStem = needsStem(c);
		} catch (e) {
			console.error('[LivePreview] Error loading volume:', e);
		}
		return visit === at && volumeNeedsStem;
	}

	// Retake of a record from the image modal. When the record is 'rejected'
	// and a new capture arrives with the same `record_id`, the backend
	// (cameras.py, NEH-208) keeps the previous images as history: it marks them
	// `is_current=false` instead of deleting them, so they remain available
	// for audit through `GET /records/{id}/rejections`. The frontend must NOT
	// delete them itself (NEH-209).
	// `fromViewport`: "Retake the last opening" (NEH-388), which has no window
	// to close and stays on this screen; its `precheck` runs with the gate
	// held, before anything is sent, and its errors are thrown on as they are.
	async function handleRetake(
		record: ApiRecord,
		fromViewport = false,
		precheck?: () => Promise<void>,
		expectedImageIds?: () => number[] | undefined
	) {
		// The modal shows a thrown error's message; this one is the catalogue's.
		if (volumeNeedsStem) throw new Error($m.lv_needs_stem);
		if (captureHeld) throw new Error($m.camwhich_needed);
		if (colourCardHeld) throw new Error($m.cc_needed);
		// The retake is sent in the record's mode (retake).
		const single = !(record.capture_mode === 'dual' || record.missing_side === 'both');
		const at = visit;
		try {
			try {
				await retake(record, fromViewport, precheck, expectedImageIds);
			} catch (error) {
				// A lens on AF: "Capture anyway" sends the same retake again, allowed.
				const anyway = await askCaptureAnyway(error, single, at);
				if (visit !== at) throw new AttemptEnded();
				if (!anyway) throw error;
				await retake(record, fromViewport, precheck, expectedImageIds, true);
			}
		} catch (error) {
			if (error instanceof AttemptEnded) throw error;
			if (
				error instanceof LastRecordChanged ||
				error instanceof LastRecordUnread ||
				(fromViewport && isRecordChanged(error))
			)
				throw error;
			console.error('[LivePreview] Error during retake:', error);
			const noStem = isConflict(error) && (await recheckStem());
			if (visit !== at) throw new AttemptEnded();
			if (noStem) throw new Error($m.lv_needs_stem, { cause: error });
			rereadAfterRefusal(error);
			// The backend's text is English; the modal shows the catalogue's.
			// The cause lets the window remove the message once the capture is found.
			throw new Error(captureErrorText(error, $m, $userRole, single, leftCameraIndex), {
				cause: error
			});
		}
	}

	// `expectedImageIds`, read when the request is sent, names the images a
	// retake from the viewport replaces (NEH-388).
	async function retake(
		record: ApiRecord,
		fromViewport = false,
		precheck?: () => Promise<void>,
		expectedImageIds?: () => number[] | undefined,
		allowLensAf = false
	) {
		const allow = allowLensAf ? { allow_lens_af: true } : {};
		// A retake is sent in the mode of the record retaken, whatever the screen
		// shows (the backend refuses another mode). A placeholder is a whole
		// opening, closed or not: only a dual capture fills it. An open one gets
		// the after-panel.
		const hole = isOpenPlaceholder(record);
		const dual = record.capture_mode === 'dual' || record.missing_side === 'both';
		const sent = await pageCapture(
			record.id,
			[record.id],
			'retake',
			!dual,
			(clientCaptureId) =>
				dual
					? camerasApi.captureDual({
							client_capture_id: clientCaptureId,
							project_name: projectName,
							collection_id: collectionId ?? undefined,
							record_id: record.id,
							expected_image_ids: expectedImageIds?.(),
							// The roles of the new images: the same camera on the left as in the viewport.
							left_camera_index: leftCameraIndex,
							rotate_deg_cam0: rotateDeg[0] ?? 0,
							rotate_deg_cam1: rotateDeg[1] ?? 0,
							...allow
						})
					: camerasApi.capture({
							client_capture_id: clientCaptureId,
							project_name: projectName,
							camera_index: 0,
							collection_id: collectionId ?? undefined,
							record_id: record.id,
							expected_image_ids: expectedImageIds?.(),
							rotate_deg: rotateDeg[0] ?? 0,
							...allow
						}),
			{
				stored: () => retakeStored(fromViewport),
				next: () => retakeNext(record, hole, fromViewport)
			},
			precheck
		);
		if (sent === null) return;

		if (!sent.result.success) {
			throw new CaptureFailed(sent.result.error);
		}
	}

	// What is true once a retake or a placeholder's fill is stored
	// (pageCapture's `after.stored`): the counters, and for "Retake the last
	// opening" the records and the turn read again.
	async function retakeStored(fromViewport: boolean) {
		pageCaptures += 1;
		noteFocusActivity();
		if (fromViewport) await Promise.all([loadRecords(), loadRetakeSummary()]);
	}

	// Where the screen goes after a retake or a placeholder's fill whose
	// request was answered (pageCapture's `after.next`); never after one the
	// background asks find later.
	async function retakeNext(record: ApiRecord, hole: boolean, fromViewport: boolean) {
		// A placeholder filled: the modal stays, and asks whether another
		// opening is missing there (NEH-317).
		if (hole) {
			// Only if the modal still shows that placeholder.
			if (inspectedRecord?.id === record.id && filled === null) {
				filled = { holeId: record.id, lastId: record.id };
				await refreshAfterFill();
			}
			return;
		}

		// From the viewport: the screen stays as it is.
		if (fromViewport) return;

		// In the guide, the next rejected record opens instead (0.2.0).
		// The modal stays open, its retake still running, until the next state
		// is on screen: LiveViewport takes no capture meanwhile.
		await continueAfterCapture();
	}

	// The only writer of `rotateDeg` (NEH-71): both the controls panel and the
	// `LiveViewport` overlay call this function, so there are never two copies
	// of the value drifting apart. If the index has no identified body (it was
	// disconnected, the mode is single and the right camera is selected, or the
	// body is reported under a placeholder id), only the local state changes,
	// and the change waits in `rotatePending` until a body is identified there.
	// Every device listing: reseeds the rotations, and asks for the camera
	// set-up on the first listing and whenever the bodies listed change
	// (NEH-343).
	//
	// A listing requested before the most recent roles save is never applied:
	// it can answer after the save with the rows from before it, and would put
	// a body's default rotation back to the one of its old role. The rule is
	// here, once, for every source of listings, each of which passes the value
	// of `rolesSaves` read when it requested the listing:
	//   - CameraControls: the read on mount and its retry loop, the reread
	//     after a white-balance calibration or a picked white balance, and the
	//     reconnect (all through `onDevicesChange`, stamped by `savesSeen`);
	//   - WhichCamera (`onDevices`): its listings are applied only while it is
	//     open and are never stamped, so they count as requested now; it closes
	//     on the save and ignores answers after that;
	//   - the answer of the roles save itself (`rolesSaved`): requested now.
	// CameraCheck lists devices for its own view and does not call this.
	// `rolesSaved` also asks CameraControls to list again, so the listings
	// dropped here are replaced by a current one.
	function applyDevices(d: CameraDevice[], requestedAt: number = rolesSaves) {
		if (requestedAt < rolesSaves) return;
		devices = d;
		const seeded = seedRotation(rotateDeg, d, rotateTouched);
		const settled = settlePendingRotations(rotatePending, d);
		rotatePending = settled.remaining;
		rotateDeg = { ...seeded.rotation, ...Object.fromEntries(settled.remaining) };
		rotateTouched = seeded.touched;
		// Applied through the single writer so the change counts as touched
		// and is saved against the body now identified at that index.
		for (const [cam, deg] of settled.apply) handleRotateDegChange(cam, deg);
		const key = hardwareKey(d);
		if (key !== lastHardwareKey) {
			lastHardwareKey = key;
			void checkSetup();
		}
	}

	function handleRotateDegChange(cam: number, deg: number) {
		// The testing account saves no orientation: the rotation stays on screen.
		if (!canSaveCameraSetup($userRole)) {
			rotateDeg = { ...rotateDeg, [cam]: deg };
			return;
		}
		markUpsideDown(cam, deg);
		const device = devices.find((d) => d.index === cam);
		if (!canSaveRotation(device)) {
			rotateDeg = { ...rotateDeg, [cam]: deg };
			rotatePending.set(cam, deg);
			return;
		}
		rotatePending.delete(cam);
		rotateTouched.set(cam, device.hardware_id);
		rotateDeg = { ...rotateDeg, [cam]: deg };
		saveOrientation(cam, device.hardware_id, deg);
	}
</script>

<!-- Full screen, without the dashboard sidebar -->
<div class="live-preview-wrapper">
	<!-- No project name while the unit hides projects (NEH-313). -->
	<TopBar
		projectName={projectsShownIn($unitState) ? projectName : ''}
		{collectionName}
		testing={inTestingSpace($userRole)}
		onBack={handleBack}
		onGoToReview={takesPartInWorkflow($userRole) && volumeChosen ? handleGoToReview : undefined}
		onCheckCameras={openCameraCheck}
		checkCamerasDisabled={pageCapturing || viewportCapturing || captureBusy}
	/>

	<!-- Cameras of another kind than the unit is set for (NEH-252): in the
	     page flow under the top bar, so it shows with the camera panel
	     collapsed and in every state of the screen; nothing when there is
	     nothing to say. -->
	<CameraKindNotice band />

	<CaptureInstruction {instruction} />

	{#if unlockShown && retakeSummary}
		<section class="turn-unlock" aria-labelledby="turn-unlock-title">
			<span class="material-symbols-outlined turn-unlock-icon" aria-hidden="true">check</span>
			<div class="turn-unlock-text">
				<h2 id="turn-unlock-title" class="turn-unlock-title">{$m.unlock_title}</h2>
				{#if retakeSummary.turn.unlockedBy}
					<p class="turn-unlock-body">{$m.unlock_body(retakeSummary.turn.unlockedBy.name)}</p>
				{/if}
			</div>
			<button class="btn btn-primary btn-lg" onclick={() => (unlockDismissed = true)}
				>{$m.unlock_cta}</button
			>
		</section>
	{/if}

	{#if setupBlocked}
		<div class="turn-stage">
			<section class="turn-block setup-blocked" aria-labelledby="setup-blocked-title">
				<div class="turn-block-head">
					<span class="material-symbols-outlined turn-block-icon" aria-hidden="true"
						>photo_camera</span
					>
					<p id="setup-blocked-title" class="turn-block-body">{$m.testing_cameras_not_set_up}</p>
				</div>
				<div class="turn-block-actions">
					<button class="btn btn-ghost" onclick={handleBack}>{$m.camwhich_leave}</button>
				</div>
			</section>
		</div>
	{:else if guidePaused}
		<div class="turn-stage">
			<section class="guide-end guide-paused" aria-labelledby="guide-paused-title">
				<span class="material-symbols-outlined guide-paused-icon" aria-hidden="true">error</span>
				{#if collectionName}<p class="guide-end-volume">{collectionName}</p>{/if}
				<p id="guide-paused-title" class="guide-end-title" role="alert">{$m.retakes_load_error}</p>
				<div class="turn-actions">
					<button class="btn btn-recapture btn-lg" disabled={guideRetrying} onclick={retryGuide}
						>{$m.common_retry}</button
					>
				</div>
			</section>
		</div>
	{:else if guideEnd}
		<div class="turn-stage">
			<section class="guide-end" aria-labelledby="guide-end-title">
				<span class="material-symbols-outlined guide-end-icon" aria-hidden="true">check_circle</span
				>
				{#if collectionName}<p class="guide-end-volume">{collectionName}</p>{/if}
				<h2 id="guide-end-title" class="guide-end-title">{$m.guide_done(guideEnd.turnNew)}</h2>
				<div class="turn-actions">
					<a class="btn btn-primary btn-lg" href="/dashboard/queue">{$m.guide_done_queue}</a>
					{#if guideEnd.other}
						<!-- Another volume on the same route: a full load, so the page reads its new address. -->
						<a
							class="btn btn-recapture btn-lg"
							data-sveltekit-reload
							href={retakeUrl(
								guideEnd.other.projectId,
								guideEnd.other.collectionId,
								guideEnd.other.firstPendingRecordId
							)}>{$m.guide_done_more}</a
						>
					{/if}
				</div>
			</section>
		</div>
	{:else if blocked}
		<div class="turn-stage">
			<section class="turn-block" aria-labelledby="turn-block-title">
				<div class="turn-block-head">
					<span class="material-symbols-outlined turn-block-icon" aria-hidden="true">lock</span>
					<h2 id="turn-block-title" class="turn-block-title">{$m.block_title}</h2>
				</div>
				<p class="turn-block-body">{$m.block_body}</p>
				{#if blockNext}
					<p class="turn-block-next">
						<svg
							width="28"
							height="28"
							viewBox="0 0 24 24"
							fill="none"
							stroke="currentColor"
							stroke-width="2"
							stroke-linecap="round"
							aria-hidden="true"><path d="M3 12a9 9 0 1 0 3-6.7" /><path d="M3 4v5h5" /></svg
						>
						<span>{$m.block_next(blockNext.name, blockNext.pending)}</span>
					</p>
				{/if}
				<div class="turn-actions">
					{#if blockNext}
						<!-- Another volume on the same route: a full load, so the page reads its new address. -->
						<a
							class="btn btn-recapture btn-lg"
							data-sveltekit-reload
							href={retakeUrl(
								blockNext.projectId,
								blockNext.collectionId,
								blockNext.firstPendingRecordId
							)}>{$m.block_cta(blockNext.name)}</a
						>
					{/if}
					<a class="btn btn-ghost btn-lg" href="/dashboard/queue">{$m.block_back}</a>
					{#if isAdmin}
						<button class="btn btn-ghost turn-block-admin" onclick={() => (turnOverride = true)}
							>{$m.block_admin}</button
						>
					{/if}
				</div>
			</section>
		</div>
	{:else}
		<div class="content-area">
			<CameraControls
				{cameraMode}
				{shutterSpeed}
				{iso}
				{aperture}
				onCameraModeChange={chooseMode}
				onShutterSpeedChange={(v) => (shutterSpeed = v)}
				onIsoChange={(v) => (iso = v)}
				onApertureChange={(v) => (aperture = v)}
				bind:this={controls}
				onDevicesChange={applyDevices}
				savesSeen={() => rolesSaves}
				onRotateDegChange={canSetUp ? handleRotateDegChange : undefined}
				{rotateDeg}
				onRescan={() => void checkSetup()}
				onSettingsClosed={() => colourCard.request()}
				onSettingsWritten={() => colourCard.request()}
				setupControls={canSetUp}
			/>

			<div class="center-column">
				<LiveViewport
					{cameraMode}
					{shutterSpeed}
					{iso}
					{aperture}
					{projectId}
					{projectName}
					{collectionId}
					{devices}
					{rotateDeg}
					onCaptureDone={handleCaptureDone}
					onRotateDegChange={canSetUp ? handleRotateDegChange : undefined}
					otherModalOpen={inspectedRecord !== null ||
						refocusOpen ||
						cameraCheckOpen ||
						setupNeeded ||
						whichByHand ||
						colourCardShown}
					captureBlocked={captureHeld || colourCardHeld}
					swapLocked={rolesLeft !== null}
					needsStem={volumeNeedsStem}
					{stemFormHref}
					{stemNote}
					onStemRefused={recheckStem}
					onCaptureRefused={rereadAfterRefusal}
					{askCaptureAnyway}
					{visitNow}
					{pageCaptures}
					pageCapturing={pageCapturing || colourCardShooting}
					{captureGate}
					setupView={!volumeChosen}
					retakeLast={lastRecord ? retakeLastRecord : undefined}
					retakeLastId={lastRecord?.id ?? null}
					captureBusy={captureLocked}
					captureCheck={viewportCheck}
					captureReconciler={reconciler}
					onRefocus={dslrUnit
						? () => {
								if (!viewportCapturing && !pageCapturing && !captureBusy) refocusOpen = true;
							}
						: undefined}
					bind:swapped
					bind:capturing={viewportCapturing}
				/>

				{#each orientationFailedCams as cam (cam)}
					<div class="lv-orientation-failed" role="alert">
						<p class="ph-error">{$m.lv_orientation_save_failed(orientationCameraName(cam))}</p>
						<button
							class="btn btn-secondary"
							disabled={savingOrientation[cam]}
							onclick={() => retryOrientation(cam)}>{$m.common_retry}</button
						>
					</div>
				{/each}

				{#if upsideDownShown}
					<div class="lv-orientation-failed lv-upside-down" role="status">
						<p class="lv-upside-down-text">{$m.lv_upside_down}</p>
						<button class="btn btn-secondary" onclick={() => (whichByHand = true)}
							>{$m.camwhich_open}</button
						>
						<button class="btn btn-ghost" onclick={() => (upsideDownCams = [])}
							>{$m.common_close}</button
						>
					</div>
				{/if}

				{#if recordsUnread}
					<div class="lv-orientation-failed lv-records-unread" role="alert">
						<p class="ph-error">{$m.lv_records_unread}</p>
						<button
							class="btn btn-secondary"
							disabled={isLoading}
							onclick={() => void loadRecords()}>{$m.common_retry}</button
						>
					</div>
				{/if}

				{#if !volumeChosen}
					<p class="setup-view-note" role="status">{$m.lv_setup_no_volume}</p>
				{:else}
					<div class="thumbnail-area">
						<ThumbnailStrip
							{records}
							{selectedRecordId}
							{cameraMode}
							disabled={captureBusy}
							onSelect={(record) => {
								if (captureBusy) return;
								filled = null;
								refreshFailed = false;
								refreshing = false;
								// The screen follows the record opened, as in openRecord.
								chooseMode(record.capture_mode === 'dual' ? 'double' : 'single');
								selectedRecordId = record.id;
								inspectedRecord = record;
							}}
						/>
					</div>
				{/if}
			</div>
		</div>
	{/if}
</div>

{#snippet guideBar(retaking: boolean)}
	{#if guide && inspectedRecord}
		{@const total = guide.total}
		<div class="lv-guide">
			<p class="lv-guide-title" id="lv-guide-title">
				{$m.guide_header(guidePosition, total, collectionName)}
			</p>
			<div
				class="lv-guide-progress"
				role="progressbar"
				aria-labelledby="lv-guide-title"
				aria-valuemin="0"
				aria-valuemax={total}
				aria-valuenow={guideDone}
			>
				<span style="width: {total > 0 ? (guideDone / total) * 100 : 0}%"></span>
			</div>
			<div class="lv-guide-row">
				<button
					class="btn btn-ghost"
					disabled={retaking || filled !== null || anotherBusy || leaving}
					onclick={skipGuided}>{$m.guide_skip}</button
				>
				{#if guideNextFolios}<span class="lv-guide-next">{$m.guide_next(guideNextFolios)}</span
					>{/if}
			</div>
		</div>
	{/if}
{/snippet}

{#snippet neighbourSpread(record: ApiRecord)}
	<div class="ph-spread">
		<div class="ph-pages">
			<!-- Left before right, then images without a role, as the grid and the strip. -->
			{#each [...(record.images ?? [])].sort((a, b) => sideOrder(a.role) - sideOrder(b.role) || a.id - b.id) as img (img.id)}
				<img
					class="ph-thumb"
					src={recordsApi.getImageThumbnailUrl(img.id)}
					alt=""
					draggable="false"
				/>
			{/each}
		</div>
		{#if record.sequence != null}<span class="ph-caption"
				>{$m.retakes_sequence(record.sequence)}</span
			>{/if}
	</div>
{/snippet}

{#snippet placeholderPanel(retaking: boolean)}
	{#if inspectedRecord}
		{@const hole = inspectedRecord}
		<div class="ph-panel">
			{#if !refreshFailed}
				<h2 class="ph-title">{$m.cap_title(null, afterSequence)}</h2>

				<div class="ph-where" role="group" aria-labelledby="ph-where-label">
					<span class="ph-label" id="ph-where-label">{$m.cap_where}</span>
					<div class="ph-row">
						{#if neighbours.prev}{@render neighbourSpread(neighbours.prev)}{/if}
						<div class="ph-spread ph-this">
							<div class="ph-pages">
								<div class="ph-empty"><MissingPage side="left" /></div>
								<div class="ph-empty"><MissingPage side="right" /></div>
							</div>
							{#if !filled && hole.sequence != null}<span class="ph-caption"
									>{$m.retakes_sequence(hole.sequence)}</span
								>{/if}
						</div>
						{#if neighbours.next}{@render neighbourSpread(neighbours.next)}{/if}
					</div>
				</div>
			{/if}

			{#if hole.missing_note || hole.missing_expected}
				<div class="ph-note">
					{#if hole.missing_request_id}<span class="ph-label">{$m.cap_from_review}</span>{/if}
					{#if hole.missing_note}<p class="ph-note-text">{hole.missing_note}</p>{/if}
					{#if hole.missing_expected}<p class="ph-expected">{hole.missing_expected}</p>{/if}
				</div>
			{/if}

			{#if filled}
				<section class="ph-after" aria-labelledby="ph-after-label">
					<span class="ph-label" id="ph-after-label">{$m.cap_after}</span>
					<p class="ph-after-q" role="status">{$m.cap_another_q(null)}</p>
					{#if anotherError}<p class="ph-error" role="alert">
							{$m.lvm_retake_error(anotherError)}
						</p>{/if}
					{#if refreshFailed}
						<p class="ph-error" role="alert">{$m.cap_refresh_error}</p>
					{/if}
					<div class="ph-actions">
						{#if refreshFailed}
							<button
								class="btn btn-secondary"
								disabled={refreshing || leaving}
								onclick={retryRefresh}>{$m.common_retry}</button
							>
						{/if}
						<button
							class="btn btn-recapture"
							disabled={anotherBusy || leaving || refreshFailed || refreshing || captureLocked}
							onclick={captureAnother}>{$m.cap_another}</button
						>
						<button
							class="btn btn-secondary"
							disabled={anotherBusy || leaving}
							onclick={continueAfterCapture}>{$m.cap_last}</button
						>
					</div>
				</section>
			{/if}

			{#if !refreshFailed}<p class="ph-order">{$m.cap_order_note(afterSequence, null)}</p>{/if}

			{#if !filled}
				<button
					class="ph-nothing"
					disabled={retaking || leaving}
					onclick={() => (closingPlaceholder = true)}>{$m.cap_nothing_link}</button
				>
			{/if}
		</div>
	{/if}
{/snippet}

{#if inspectedRecord}
	<!-- Keyed, so that the next record of the guide opens with a fresh modal. -->
	{#key inspectedRecord.id}
		<ImageViewerModal
			record={inspectedRecord}
			{cameraMode}
			onClose={closeInspected}
			onRetake={handleRetake}
			guide={guide ? guideBar : undefined}
			pending={pendingIds.includes(inspectedRecord.id)}
			placeholder={placeholderPanel}
			offerCapture={filled === null && !leaving}
			busy={anotherBusy || leaving}
			{captureLocked}
			captureNote={noticeText($cameraStatus.notice)}
			restorable={volumeRestorable?.collectionId === collectionId
				? volumeRestorable.restorable
				: undefined}
		/>
	{/key}
{/if}

{#if lensAf}
	<LensAfDialog side={lensAf.side} onAnswer={answerLensAf} />
{/if}

{#if refocusOpen}
	<RefocusModal leftIndex={leftCameraIndex} onClose={closeRefocus} {captureGate} />
{/if}

{#if cameraCheckOpen}
	<CameraCheck
		leftIndex={leftCameraIndex}
		projectName={projectsShownIn($unitState) ? projectName : ''}
		{collectionName}
		{rotateDeg}
		onRotateDegChange={canSetUp ? handleRotateDegChange : undefined}
		{savingOrientation}
		onClose={() => {
			cameraCheckOpen = false;
			colourCard.request();
		}}
		onRefocusClosed={noteFocusActivity}
		onChangeRoles={canSetUp ? () => (whichByHand = true) : undefined}
		zoomControls={canSetUp}
		{captureGate}
		onSettingsWritten={() => colourCard.request()}
	/>
{/if}

{#if canSetUp && (setupNeeded || whichByHand)}
	<WhichCamera
		setup={cameraSetup}
		cancellable={!setupNeeded}
		projectName={projectsShownIn($unitState) ? projectName : ''}
		{collectionName}
		{rotateDeg}
		onRotateDegChange={handleRotateDegChange}
		{savingOrientation}
		onSaved={rolesSaved}
		onCancel={() => (whichByHand = false)}
		onReread={checkSetup}
		onLeave={handleBack}
		onDevices={applyDevices}
	/>
{/if}

{#if colourCardShown}
	{#key collectionId}
		<ColourCardStep
			{collectionId}
			captureMode={cameraMode === 'double' ? 'dual' : 'single'}
			leftIndex={leftCameraIndex}
			reason={colourCard.state?.reason ?? null}
			cameraName={orientationCameraName}
			projectName={projectsShownIn($unitState) ? projectName : ''}
			{collectionName}
			captureGate={stepGate}
			stamp={() => colourCard.stamp()}
			onEvidence={(item) => colourCard.evidence(item)}
			need={() => colourCard.need}
			onLeave={handleBack}
			onBusy={(busy) => (colourCardShooting = busy)}
			onWorking={(busy) => (colourCardStepBusy = busy)}
		/>
	{/key}
{/if}

{#if closingPlaceholder && inspectedRecord}
	<CloseMissingDialog
		record={inspectedRecord}
		onCancel={() => (closingPlaceholder = false)}
		onClosed={handlePlaceholderClosed}
	/>
{/if}

<style>
	/* ── The recapture turn (0.2.0) ── */
	.turn-stage {
		flex: 1;
		min-height: 0;
		display: flex;
		align-items: center;
		justify-content: center;
		padding: 24px;
		overflow-y: auto;
		background: repeating-linear-gradient(
			135deg,
			var(--color-bg) 0 22px,
			var(--color-surface) 22px 44px
		);
	}
	.turn-block,
	.guide-end {
		width: min(720px, 100%);
		box-sizing: border-box;
		padding: 32px;
		display: flex;
		flex-direction: column;
		gap: 16px;
		background-color: var(--color-surface);
		border-radius: var(--radius-xl);
	}
	.turn-block {
		border: 2px solid var(--color-highlight);
	}
	.turn-block-head {
		display: flex;
		align-items: center;
		gap: 14px;
	}
	.turn-block-icon {
		font-size: 40px;
		color: var(--color-highlight);
	}
	.turn-block-title {
		margin: 0;
		font-size: var(--text-h2);
		font-weight: var(--fw-black);
		color: var(--color-light);
	}
	.turn-block-body {
		margin: 0;
		font-size: var(--text-lead);
		line-height: 1.5;
		color: var(--color-light);
	}
	.turn-block-next {
		display: flex;
		align-items: center;
		gap: 12px;
		margin: 0;
		padding: 14px 16px;
		border-radius: var(--radius-md);
		background-color: var(--color-surface-alt-2);
		border: 1px solid rgba(225, 183, 120, 0.5);
		font-size: var(--text-base);
		line-height: 1.5;
		color: var(--color-light);
	}
	.turn-block-next svg {
		flex-shrink: 0;
		color: var(--color-highlight);
	}
	.turn-actions {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 12px;
	}
	.turn-block-admin {
		margin-left: auto;
		border-style: dashed;
		color: var(--color-light-grey);
	}

	.turn-unlock {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 12px 20px;
		padding: 16px 24px;
		background-color: var(--color-success-bg);
		border-bottom: 2px solid var(--color-success);
		flex-shrink: 0;
	}
	.turn-unlock-icon {
		font-size: 32px;
		color: var(--color-success);
	}
	.turn-unlock-text {
		flex: 1;
		min-width: 16rem;
		display: flex;
		flex-direction: column;
		gap: 4px;
	}
	.turn-unlock-title {
		margin: 0;
		font-size: var(--text-lead);
		font-weight: var(--fw-extrabold);
		color: var(--color-light);
	}
	.turn-unlock-body {
		margin: 0;
		font-size: var(--text-base);
		line-height: 1.5;
		color: var(--color-light);
	}

	.guide-end {
		align-items: center;
		text-align: center;
		border: 1px solid var(--border-color);
		border-top: 3px solid var(--color-success);
	}
	.guide-end-icon {
		font-size: 56px;
		color: var(--color-success);
	}
	.guide-end-volume {
		margin: 0;
		font-size: var(--text-sm);
		font-weight: var(--fw-bold);
		color: var(--color-light-grey);
	}
	.guide-end-title {
		margin: 0;
		font-size: var(--text-h3);
		font-weight: var(--fw-extrabold);
		line-height: 1.3;
		color: var(--color-light);
	}
	.guide-end .turn-actions {
		justify-content: center;
	}
	.guide-paused {
		border-top-color: var(--color-error);
	}
	.guide-paused-icon {
		font-size: 56px;
		color: var(--color-error);
	}

	/* The guide inside the retake modal. */
	.lv-guide {
		display: flex;
		flex-direction: column;
		gap: 8px;
		padding: 10px 16px;
		border-bottom: 2px solid var(--color-highlight);
		flex-shrink: 0;
	}
	.lv-guide-title {
		margin: 0;
		font-size: var(--text-lead);
		font-weight: var(--fw-extrabold);
		color: var(--color-light);
	}
	.lv-guide-progress {
		height: 8px;
		border-radius: var(--radius-full);
		background-color: var(--color-surface-alt-2);
		overflow: hidden;
	}
	.lv-guide-progress span {
		display: block;
		height: 100%;
		background-color: var(--color-highlight);
	}
	.lv-guide-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 8px 12px;
	}
	.lv-guide-next {
		margin-left: auto;
		font-size: var(--text-sm);
		color: var(--color-light-grey);
	}

	/* Capturing into a placeholder (NEH-317). */
	.ph-panel {
		flex: 1;
		min-height: 0;
		overflow-y: auto;
		display: flex;
		flex-direction: column;
		gap: 16px;
		padding: 16px;
	}
	.ph-title {
		margin: 0;
		font-size: var(--text-h3);
		font-weight: var(--fw-extrabold);
		color: var(--color-light);
	}
	.ph-label {
		font-size: var(--text-xs);
		font-weight: var(--fw-bold);
		letter-spacing: 0.05em;
		text-transform: uppercase;
		color: var(--color-light-grey);
	}
	.ph-where {
		display: flex;
		flex-direction: column;
		gap: 8px;
	}
	.ph-row {
		display: flex;
		align-items: flex-start;
		gap: 16px;
		flex-wrap: wrap;
	}
	.ph-spread {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: 4px;
	}
	.ph-pages {
		display: flex;
		gap: 4px;
		height: 140px;
	}
	.ph-thumb {
		height: 100%;
		width: auto;
		max-width: 110px;
		object-fit: contain;
		border-radius: var(--radius-sm);
		background-color: var(--color-surface-alt);
	}
	.ph-empty {
		width: 105px;
		height: 100%;
	}
	.ph-this .ph-pages {
		padding: 4px;
		border: 1px dashed var(--color-warning);
		border-radius: var(--radius-md);
	}
	.ph-caption {
		font-size: var(--text-xs);
		color: var(--color-light-grey);
	}
	.ph-note {
		display: flex;
		flex-direction: column;
		gap: 4px;
		padding: 8px 12px;
		border-left: 3px solid var(--color-warning);
		border-radius: var(--radius-sm);
		background-color: var(--color-surface-alt);
	}
	.ph-note-text {
		margin: 0;
		font-size: var(--text-sm);
		line-height: 1.4;
		color: var(--color-light);
		white-space: pre-wrap;
		overflow-wrap: anywhere;
	}
	.ph-expected {
		margin: 0;
		font-size: var(--text-sm);
		color: var(--color-light-grey);
		overflow-wrap: anywhere;
	}
	.ph-after {
		display: flex;
		flex-direction: column;
		gap: 8px;
		padding: 12px;
		border: 2px solid var(--color-highlight);
		border-radius: var(--radius-md);
	}
	.ph-after-q {
		margin: 0;
		font-size: var(--text-lead);
		font-weight: var(--fw-bold);
		color: var(--color-light);
	}
	.ph-actions {
		display: flex;
		flex-wrap: wrap;
		gap: 12px;
	}
	.ph-error {
		margin: 0;
		font-size: var(--text-sm);
		color: var(--color-error);
	}
	/* NEH-351: the set-up view's line, where the thumbnail strip goes. */
	.setup-view-note {
		flex-shrink: 0;
		margin: 0;
		padding: 12px 16px;
		border-top: 1px solid var(--border-color);
		font-size: var(--text-base);
		line-height: 1.4;
		color: var(--color-light);
	}
	/* A failed orientation save, under the viewer. */
	.lv-orientation-failed {
		flex-shrink: 0;
		display: flex;
		align-items: center;
		gap: 12px;
		padding: 8px 12px;
		border-left: 3px solid var(--color-error);
		background-color: var(--color-surface-alt);
	}
	.lv-upside-down {
		flex-wrap: wrap;
		border-left-color: var(--color-warning);
	}
	.lv-upside-down-text {
		flex: 1 1 16rem;
		margin: 0;
		font-size: var(--text-sm);
		line-height: 1.4;
		color: var(--color-light);
	}
	.lv-orientation-failed .ph-error {
		flex: 1;
		line-height: 1.4;
	}
	.ph-order {
		margin: 0;
		font-size: var(--text-sm);
		line-height: 1.5;
		color: var(--color-light-grey);
	}
	.ph-nothing {
		align-self: flex-start;
		min-height: var(--touch-target-min);
		padding: 0;
		border: none;
		background: none;
		font-family: var(--font-family);
		font-size: var(--text-sm);
		color: var(--color-secondary);
		text-decoration: underline;
		cursor: pointer;
	}
	.ph-nothing:disabled {
		opacity: 0.5;
		cursor: not-allowed;
	}
</style>
