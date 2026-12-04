<script lang="ts">
	// ============================================================================
	// The Overview's notice in "Needs attention" for the volumes with new
	// records not sent to review (NEH-457), from GET /collections/to-send,
	// which the page loads for the roles that send to review: volumes sent
	// to review before, holding captured records promote would send, with no
	// retake left. Nothing is drawn while no volume is listed.
	//
	// "Volumes with records to send" lists every volume, as "Volumes with
	// retakes" (RetakeBand) does: its name, its stem, how many records a send
	// hands over, and a button that sends them through the volume page's own
	// confirmation and refusal (HandoverControls). After every answer to a
	// send, accepted or refused, `onChanged` reads the list again (and the
	// page's other counts the send changes), so a row leaves when nothing is
	// left to send in its volume and shows the count read again otherwise.
	// The confirmation's count is the row's, as last read.
	//
	// One row at a time: from a row's confirmation until its re-read and
	// result are done, the send buttons of every row are disabled, and
	// focus is moved only then, never while a dialog is open.
	//
	// The result is reported on a line of this entry's own, below the rows
	// and outside the block, so it stays when the row or the whole block is
	// removed: which volume's records were sent, or the volume page's message
	// for a refusal. Its two live regions (status, and alert for an error)
	// are in the page whenever the list was read. When the row that was sent is gone, focus goes
	// to the button of the row now in its place, or of the row before it,
	// and to the line itself when no row is left.
	// ============================================================================
	//
	// Version: 0.4.1

	import { tick } from 'svelte';
	import type { VolumeToSend } from '$lib/api';
	import { m } from '$lib/i18n';
	import HandoverControls from '$lib/components/HandoverControls.svelte';
	import AttentionNotice from './AttentionNotice.svelte';

	let {
		volumes,
		onChanged
	}: { volumes: VolumeToSend[] | null; onChanged: () => Promise<boolean> } = $props();

	let listEl = $state<HTMLElement | null>(null);
	let statusEl = $state<HTMLElement | null>(null);
	let alertEl = $state<HTMLElement | null>(null);
	let result = $state<{ kind: 'success' | 'error'; text: string } | null>(null);
	// True from a row's confirmation until its send is over, re-read included.
	let sending = $state(false);
	// The row a send was answered for, by its place in the list before the list was read again.
	let answeredAt = -1;
	// The volume whose row is to be checked for focus once its send is over.
	let reported: { collectionId: number; kind: 'success' | 'error' } | null = null;

	async function answered(collectionId: number): Promise<boolean> {
		answeredAt = volumes?.findIndex((v) => v.collectionId === collectionId) ?? -1;
		return onChanged();
	}

	function report(
		v: VolumeToSend,
		notice: { kind: 'success' | 'error'; text: string; promoted?: number }
	) {
		result = {
			kind: notice.kind,
			text:
				notice.kind === 'success' && notice.promoted
					? $m.dash_unsent_sent(v.name, notice.promoted)
					: notice.text
		};
		reported = { collectionId: v.collectionId, kind: notice.kind };
	}

	async function sendingChanged(now: boolean) {
		sending = now;
		if (now) {
			reported = null;
			return;
		}
		const done = reported;
		reported = null;
		await tick();
		if (!done || document.querySelector('[role="dialog"]')) return;
		if (volumes?.some((row) => row.collectionId === done.collectionId)) return;
		// The list element outlives the block for a moment when the last row goes: only a list still in the page counts.
		const buttons = listEl?.isConnected
			? listEl.querySelectorAll<HTMLButtonElement>('.us-row-cta')
			: null;
		if (buttons && buttons.length > 0 && answeredAt >= 0) {
			buttons[Math.min(answeredAt, buttons.length - 1)].focus();
		} else {
			(done.kind === 'error' ? alertEl : statusEl)?.focus();
		}
	}
</script>

{#if volumes && volumes.length > 0}
	<div data-unsent-volumes>
		<AttentionNotice icon="warn" labelledby="us-title">
			<h3 id="us-title" class="notice-title">{$m.dash_unsent_title(volumes.length)}</h3>
			<p class="notice-body">{$m.dash_unsent_body}</p>

			<section class="us-vols" aria-labelledby="us-vols-title">
				<h4 id="us-vols-title" class="us-vols-title">{$m.dash_unsent_list_title}</h4>
				<ul class="us-list" bind:this={listEl}>
					{#each volumes as v (v.collectionId)}
						<li class="us-row">
							<span class="us-name">{v.name}</span>
							{#if v.filenameStem}<span class="us-stem">{v.filenameStem}</span>{/if}
							<span class="us-count">{$m.dash_unsent_count(v.toSend)}</span>
							<HandoverControls
								records={[]}
								collectionId={v.collectionId}
								toSend={v.toSend}
								onChanged={() => answered(v.collectionId)}
								onNotice={(notice) => report(v, notice)}
								onSending={sendingChanged}
							>
								{#snippet trigger(open: () => void, busy: boolean)}
									<button
										type="button"
										class="btn btn-primary us-row-cta"
										disabled={busy || sending}
										aria-label={$m.dash_unsent_send_label(v.name)}
										onclick={open}>{$m.col_handover_confirm_submit}</button
									>
								{/snippet}
							</HandoverControls>
						</li>
					{/each}
				</ul>
			</section>
		</AttentionNotice>
	</div>
{/if}
<!-- Outside the block, so the result outlives the row it reports on; in the
     page whenever the list was read, so a screen reader hears the text put
     into it. While it holds a result it counts as a notice, so "Needs
     attention" stays drawn after the last row goes. -->
{#if volumes !== null || result}
	<div class="us-result" data-unsent-result data-attention-notice={result ? '' : undefined}>
		<p role="status" tabindex="-1" bind:this={statusEl}>
			{result?.kind === 'success' ? result.text : ''}
		</p>
		<p class="error" role="alert" tabindex="-1" bind:this={alertEl}>
			{result?.kind === 'error' ? result.text : ''}
		</p>
	</div>
{/if}

<style>
	.us-vols {
		display: flex;
		flex-direction: column;
	}
	.us-vols-title {
		margin: 8px 0 0;
		font-size: var(--text-sm);
		font-weight: var(--fw-bold);
		color: var(--color-light-grey);
		text-transform: uppercase;
		letter-spacing: 0.05em;
	}
	.us-list {
		list-style: none;
		margin: 8px 0 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: 8px;
	}
	.us-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: 8px 16px;
		min-height: 56px;
		padding: 8px 16px;
		border-radius: var(--radius-md);
		border: 1px solid var(--border-color);
		background-color: var(--color-surface);
	}
	.us-name {
		min-width: 7rem;
		font-weight: var(--fw-bold);
		color: var(--color-light);
	}
	.us-stem {
		flex: 1;
		min-width: 9rem;
		font-size: var(--text-xs);
		color: var(--color-light-grey);
		overflow-wrap: anywhere;
	}
	.us-count {
		margin-left: auto;
		min-width: 8rem;
		text-align: right;
		font-size: var(--text-sm);
		font-weight: var(--fw-bold);
		color: var(--color-light);
		font-variant-numeric: tabular-nums;
	}
	.us-result p {
		margin: 8px 0 0;
		font-size: var(--text-sm);
		color: var(--color-light);
	}
	.us-result p:empty {
		margin: 0;
	}
	.us-result .error {
		color: var(--color-error);
	}
	.us-row-cta {
		padding: 8px 14px;
		font-size: var(--text-sm);
	}
</style>
