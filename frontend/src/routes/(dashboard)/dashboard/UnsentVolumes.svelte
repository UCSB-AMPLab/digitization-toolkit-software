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
	// confirmation, refusal and notice (HandoverControls). After a send the
	// backend accepted, `onSent` takes the row out, and focus goes to the
	// button of the row now in its place, or of the row before it.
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
		onSent
	}: { volumes: VolumeToSend[] | null; onSent: (collectionId: number) => void } = $props();

	let listEl = $state<HTMLElement | null>(null);

	async function sent(collectionId: number) {
		const at = volumes?.findIndex((v) => v.collectionId === collectionId) ?? -1;
		onSent(collectionId);
		await tick();
		const buttons = listEl?.querySelectorAll<HTMLButtonElement>('.us-row-cta');
		if (!buttons || buttons.length === 0 || at < 0) return;
		buttons[Math.min(at, buttons.length - 1)].focus();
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
								onChanged={async () => true}
								onSent={() => sent(v.collectionId)}
							>
								{#snippet trigger(open: () => void, busy: boolean)}
									<button
										type="button"
										class="btn btn-primary us-row-cta"
										disabled={busy}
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
	.us-row-cta {
		padding: 8px 14px;
		font-size: var(--text-sm);
	}
</style>
