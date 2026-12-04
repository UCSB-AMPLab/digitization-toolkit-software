<script lang="ts">
	// ============================================================================
	// Handover controls (NEH-260): "Enviar a revisión" and "Retirar de revisión"
	// in a volume's top bar, with their confirmation and refusal dialogs and the
	// notice that reports the result.
	//
	// Shown to operators and admins only; the backend refuses both calls to
	// anyone else (allow_contributor in collections.py).
	//
	// A volume with any record pending a retake cannot be handed over (0.2.0):
	// the backend refuses the promotion with a 409 `recaptures_pending`. Its
	// pending counts the rejected records and those prepared for retake, which
	// the records do not show, so the page passes `pending` from the recapture
	// summary; without it, the rejected records are counted. While anything is pending
	// the send button is disabled, says how many retakes are left, and carries
	// a hint underneath.
	//
	// A record that misses a side (0.3.2) is pending, but the backend's promote
	// leaves it captured and sends the others: it locks the send only when no
	// other record is left to send ($lib/handover). The page passes how many
	// of the pending records miss a side (`missingSide`); without it, the
	// captured records that miss a side are counted.
	//
	// The Overview's "Needs attention" sends one volume's new records from a
	// row (NEH-457) through this same confirmation, refusal and notice. It
	// passes no records, the number promote would send (`toSend`, from GET
	// /collections/to-send), its own button (`trigger`, given the function
	// that opens the confirmation and whether a send is in flight) in place
	// of the top bar's, and `onNotice`, which takes the notice to draw it
	// outside the row (the row can be gone by then), with how many records
	// were sent when the notice reports a send. Every answered send reaches
	// `onNotice`, the refusal over records that cannot go (which also opens
	// its dialog) included. A refusal then names its records by their
	// fallback titles.
	//
	// After every answer to a send, accepted or refused, `onChanged` is
	// called, so the caller reads again what the send may have changed.
	// `onSending` is told when a send starts (the confirmation) and when it
	// is over (after that re-read and the notice), so a caller with several
	// of these can hold the others meanwhile.
	// ============================================================================
	//
	// Version: 0.4.1

	import { tick, type Snippet } from 'svelte';
	import { collectionsApi, type Record } from '$lib/api';
	import { m } from '$lib/i18n';
	import { alwaysReachable, dismissible } from '$lib/dialog';
	import {
		handoverCounts,
		handoverLock,
		handoverOffer,
		missingSideCount,
		promoteBlockers
	} from '$lib/handover';
	import { recapturesPendingCount } from '$lib/recapture-turn';

	let {
		records,
		collectionId,
		pending = null,
		missingSide = null,
		toSend = null,
		trigger,
		onNotice,
		onSending,
		onChanged
	}: {
		records: Record[];
		collectionId: number;
		// The backend's pending count for the volume, when known.
		pending?: number | null;
		// How many of those miss a side, when known.
		missingSide?: number | null;
		// How many records a send hands over, when the records are not given.
		toSend?: number | null;
		// A button of the caller's in place of the top bar's: open() asks for the confirmation.
		trigger?: Snippet<[open: () => void, busy: boolean]>;
		// Takes the notice instead of drawing it here; `promoted` is set when it reports an accepted send.
		onNotice?: (notice: { kind: 'success' | 'error'; text: string; promoted?: number }) => void;
		// True when a send starts, false once it is over, re-read and notice included.
		onSending?: (sending: boolean) => void;
		// Reloads the records; resolves false if the list could not be refreshed.
		onChanged: () => Promise<boolean>;
	} = $props();

	let counts = $derived(handoverCounts(records));
	let sendCount = $derived(toSend ?? counts.captured);
	let offer = $derived(handoverOffer(counts));
	let missingCount = $derived(missingSide ?? missingSideCount(records));
	let pendingCount = $derived(pending ?? counts.rejected + missingCount);
	let lockCount = $derived(handoverLock(pendingCount, missingCount, offer));

	let dialog = $state<'send' | 'take-back' | 'refused' | null>(null);
	let busy = $state(false);
	let blockers = $state<number[]>([]);
	let notice = $state<{ kind: 'success' | 'error'; text: string } | null>(null);
	let noticeTimer: ReturnType<typeof setTimeout> | undefined;

	let controlsEl = $state<HTMLElement | null>(null);
	let cardEl = $state<HTMLElement | null>(null);
	// Where focus was when a dialog opened, to put it back on close.
	let returnTo: HTMLElement | null = null;

	let blockerTitles = $derived(
		blockers.map((id) => records.find((r) => r.id === id)?.title || $m.record_fallback_title(id))
	);

	function showNotice(kind: 'success' | 'error', text: string, promoted?: number) {
		if (onNotice) {
			onNotice({ kind, text, promoted });
			return;
		}
		clearTimeout(noticeTimer);
		notice = { kind, text };
		// An error stays until it is closed; a success clears itself.
		if (kind === 'success') noticeTimer = setTimeout(() => (notice = null), 6000);
	}

	function openDialog(d: 'send' | 'take-back') {
		returnTo = document.activeElement as HTMLElement | null;
		dialog = d;
	}

	// Back to the control that opened the dialog, or, when an action has
	// removed or disabled it, to the first handover control still enabled.
	async function restoreFocus() {
		await tick();
		const back = returnTo;
		returnTo = null;
		if (back?.isConnected && !(back as HTMLButtonElement).disabled) {
			back.focus();
			return;
		}
		// The bar's other controls (camera, user menu) stay when no handover
		// control is left, for instance after a send that found nothing to send.
		const bar = controlsEl?.parentElement;
		// The notice's close button is left out: the notice can expire.
		const next =
			bar?.querySelector<HTMLButtonElement>('.handover-btn:not(:disabled)') ??
			[...(bar?.querySelectorAll<HTMLButtonElement>('button:not(:disabled)') ?? [])].find(
				(b) => !b.closest('.handover-notice')
			);
		next?.focus();
	}

	function closeDialog() {
		if (busy) return;
		dialog = null;
		restoreFocus();
	}

	// After a change the server accepted: report it, unless the records could
	// not be reloaded, in which case the counts on screen may be out of date.
	async function reportChange(text: string, promoted?: number) {
		const fresh = await onChanged();
		showNotice(fresh ? 'success' : 'error', fresh ? text : $m.col_records_reload_error, promoted);
	}

	async function confirmSend() {
		busy = true;
		onSending?.(true);
		try {
			const { promoted } = await collectionsApi.promote(collectionId);
			dialog = null;
			await reportChange(
				promoted > 0 ? $m.col_handover_sent(promoted) : $m.col_handover_nothing_to_send,
				promoted
			);
		} catch (err) {
			const ids = promoteBlockers(err);
			if (ids) {
				// Reload first so the titles in the refusal are the current ones.
				await onChanged();
				// A caller that draws its own result line gets the refusal too, so
				// the line does not keep an earlier result; the dialog is shown as well.
				onNotice?.({ kind: 'error', text: $m.col_handover_refused_body(ids.length) });
				blockers = ids;
				dialog = 'refused';
				// The card stays mounted while its contents change, and the button
				// that had focus is gone: put focus back on the card.
				await tick();
				cardEl?.focus();
			} else {
				dialog = null;
				const pending = recapturesPendingCount(err);
				if (pending !== null) {
					// The records on screen were out of date: reload, so the button
					// says what the backend said.
					await onChanged();
					showNotice('error', $m.err_recaptures_pending(pending));
				} else {
					// Whatever the answer was, the records may have changed meanwhile.
					await onChanged();
					showNotice('error', $m.col_handover_send_error);
				}
			}
		} finally {
			busy = false;
			if (dialog === null) restoreFocus();
			onSending?.(false);
		}
	}

	async function confirmTakeBack() {
		busy = true;
		try {
			const { taken_back } = await collectionsApi.takeBack(collectionId);
			dialog = null;
			await reportChange(
				taken_back > 0 ? $m.col_takeback_done(taken_back) : $m.col_takeback_nothing
			);
		} catch {
			dialog = null;
			showNotice('error', $m.col_takeback_error);
		} finally {
			busy = false;
			if (dialog === null) restoreFocus();
		}
	}

	function handleKeydown(e: KeyboardEvent) {
		if (!dialog) return;
		// Keep Tab inside the dialog: aria-modal tells assistive technology the
		// rest of the page is inert, but it does not stop the focus leaving.
		if (e.key === 'Tab' && cardEl) {
			const items = [...cardEl.querySelectorAll<HTMLElement>('button:not(:disabled)')];
			// The banner's Reload stays reachable, before the first button (lib/dialog.ts),
			// also while every button of the dialog is disabled.
			const extra = alwaysReachable().filter((el) => !cardEl!.contains(el));
			if (items.length === 0) {
				e.preventDefault();
				const here = extra.indexOf(document.activeElement as HTMLElement);
				const next = here === -1 ? extra[0] : extra[here + 1];
				(next ?? cardEl).focus();
				return;
			}
			const first = items[0],
				last = items[items.length - 1];
			const active = document.activeElement;
			const at = extra.indexOf(active as HTMLElement);
			if (at !== -1) {
				e.preventDefault();
				if (e.shiftKey) (at > 0 ? extra[at - 1] : last).focus();
				else (at < extra.length - 1 ? extra[at + 1] : first).focus();
				return;
			}
			const outside = !cardEl.contains(active);
			if (e.shiftKey && (active === first || active === cardEl || outside)) {
				e.preventDefault();
				(extra.length > 0 && !outside ? extra[extra.length - 1] : last).focus();
			} else if (!e.shiftKey && (active === last || outside)) {
				e.preventDefault();
				(extra.length > 0 && !outside ? extra[0] : first).focus();
			}
		}
	}

	function focusOnOpen(node: HTMLElement) {
		node.focus();
	}
</script>

<svelte:window onkeydown={handleKeydown} />

<span class="handover-controls" bind:this={controlsEl}>
	{#if trigger}
		{@render trigger(() => openDialog('send'), busy)}
	{:else}
		{#if offer.takeBack}
			<button
				class="btn btn-ghost handover-btn"
				disabled={busy}
				onclick={() => openDialog('take-back')}
			>
				{$m.col_handover_take_back}
			</button>
		{/if}
		{#if lockCount > 0}
			<span class="handover-blocked">
				<button
					class="btn btn-primary handover-btn"
					data-tour="entregar"
					disabled
					aria-describedby="handover-hint"
				>
					<span class="material-symbols-outlined" style="font-size:16px" aria-hidden="true"
						>lock</span
					>
					{$m.vol_handover_disabled(lockCount)}
				</button>
				<span id="handover-hint" class="handover-hint">{$m.vol_handover_hint}</span>
			</span>
		{:else if offer.send}
			<button
				class="btn btn-primary handover-btn"
				data-tour="entregar"
				disabled={busy}
				onclick={() => openDialog('send')}
			>
				{offer.send === 'new' ? $m.col_handover_send_new(sendCount) : $m.col_handover_send}
			</button>
		{/if}
	{/if}
</span>

{#if dialog}
	<div
		class="handover-backdrop"
		use:dismissible={{ onDismiss: closeDialog, escape: !busy, backdrop: !busy }}
	>
		<div
			class="handover-card dialog-fit"
			role="dialog"
			aria-modal="true"
			aria-labelledby="handover-title"
			tabindex="-1"
			bind:this={cardEl}
			use:focusOnOpen
		>
			{#if dialog === 'send'}
				<h3 id="handover-title" class="handover-title">{$m.col_handover_confirm_title}</h3>
				<p class="handover-body">{$m.col_handover_confirm_body(sendCount)}</p>
				<p class="handover-body">{$m.col_handover_confirm_undo(sendCount)}</p>
				<div class="handover-actions">
					<button class="btn btn-ghost" disabled={busy} onclick={closeDialog}
						>{$m.common_cancel}</button
					>
					<button class="btn btn-primary" disabled={busy} onclick={confirmSend}
						>{$m.col_handover_confirm_submit}</button
					>
				</div>
			{:else if dialog === 'take-back'}
				<h3 id="handover-title" class="handover-title">{$m.col_takeback_confirm_title}</h3>
				<p class="handover-body">{$m.col_takeback_confirm_body(counts.inReview)}</p>
				{#if counts.approved + counts.rejected > 0}
					<p class="handover-body">
						{$m.col_takeback_confirm_kept(counts.approved, counts.rejected)}
					</p>
				{/if}
				<div class="handover-actions">
					<button class="btn btn-ghost" disabled={busy} onclick={closeDialog}
						>{$m.common_cancel}</button
					>
					<button class="btn btn-primary" disabled={busy} onclick={confirmTakeBack}
						>{$m.col_takeback_confirm_submit}</button
					>
				</div>
			{:else if dialog === 'refused'}
				<h3 id="handover-title" class="handover-title">{$m.col_handover_refused_title}</h3>
				<p class="handover-body">{$m.col_handover_refused_body(blockers.length)}</p>
				<ul class="handover-blockers">
					{#each blockerTitles as title, i (i)}
						<li>{title}</li>
					{/each}
				</ul>
				<p class="handover-body handover-muted">{$m.col_handover_refused_unchanged}</p>
				<div class="handover-actions">
					<button class="btn btn-ghost" onclick={closeDialog}>{$m.common_close}</button>
				</div>
			{/if}
		</div>
	</div>
{/if}

{#if notice}
	<!-- The live region is the message alone, so a screen reader does not
       read the icon's ligature name or the close button with it. -->
	<div class="handover-notice {notice.kind}">
		<span class="material-symbols-outlined" aria-hidden="true"
			>{notice.kind === 'error' ? 'error' : 'check_circle'}</span
		>
		<span class="handover-notice-text" role={notice.kind === 'error' ? 'alert' : 'status'}
			>{notice.text}</span
		>
		<button
			class="handover-notice-close"
			onclick={() => (notice = null)}
			aria-label={$m.common_close}
		>
			<span class="material-symbols-outlined" aria-hidden="true">close</span>
		</button>
	</div>
{/if}

<style>
	/* The wrapper adds no box: the buttons sit in the top bar's own row. */
	.handover-controls {
		display: contents;
	}

	/* Same pill shape as the camera button beside it in the top bar. */
	.handover-btn {
		border-radius: var(--radius-full);
		font-size: var(--text-sm);
		font-weight: var(--fw-bold);
	}

	/* The disabled send button with its hint underneath (0.2.0). */
	.handover-blocked {
		display: inline-flex;
		flex-direction: column;
		align-items: flex-end;
		gap: 4px;
	}
	.handover-hint {
		max-width: 22rem;
		font-size: var(--text-xs);
		line-height: 1.3;
		color: var(--color-light-grey);
		text-align: right;
	}

	.handover-backdrop {
		position: fixed;
		inset: 0;
		background-color: rgba(0, 0, 0, 0.65);
		display: flex;
		align-items: center;
		justify-content: center;
		z-index: 300;
		padding: 24px;
	}
	.handover-card {
		background-color: var(--color-surface);
		border: 1px solid var(--border-color);
		border-radius: var(--radius-xl);
		padding: 28px;
		width: 100%;
		max-width: 480px;
		display: flex;
		flex-direction: column;
		gap: 12px;
		box-shadow: var(--shadow-lg);
		outline: none;
	}
	.handover-title {
		font-size: var(--text-h4);
		font-weight: var(--fw-bold);
		color: var(--color-light);
		margin: 0;
	}
	.handover-body {
		font-size: var(--text-base);
		color: var(--color-light);
		line-height: 1.5;
		margin: 0;
	}
	.handover-muted {
		color: var(--color-light-grey);
	}
	.handover-blockers {
		margin: 0;
		padding: 0 0 0 20px;
		max-height: 200px;
		overflow-y: auto;
		color: var(--color-light);
	}
	.handover-actions {
		display: flex;
		justify-content: flex-end;
		gap: 8px;
		margin-top: 8px;
	}

	.handover-notice {
		position: fixed;
		top: 84px;
		right: 16px;
		z-index: 350;
		display: flex;
		align-items: center;
		gap: 8px;
		max-width: 420px;
		padding: 8px 8px 8px 16px;
		border-radius: var(--radius-md);
		border: 1px solid;
		font-size: var(--text-base);
		color: var(--color-light);
		box-shadow: var(--shadow-md);
	}
	.handover-notice.success {
		background-color: var(--color-surface);
		border-color: var(--color-success);
	}
	.handover-notice.success .material-symbols-outlined:first-child {
		color: var(--color-success);
	}
	.handover-notice.error {
		background-color: var(--color-surface);
		border-color: var(--color-error);
	}
	.handover-notice.error .material-symbols-outlined:first-child {
		color: var(--color-error);
	}
	.handover-notice-text {
		flex: 1;
	}
	.handover-notice-close {
		display: flex;
		align-items: center;
		justify-content: center;
		min-width: var(--touch-target-min);
		min-height: var(--touch-target-min);
		border: none;
		background: none;
		color: var(--color-light-grey);
		cursor: pointer;
	}
</style>
