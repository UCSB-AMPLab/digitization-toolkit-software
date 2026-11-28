<script lang="ts">
	// The question the capture screen asks when the backend refused a capture
	// because a lens reads AF (NEH-335, src/lib/lens-af.ts): which camera
	// reads AF, why that matters, how to set it right, and the two answers.
	// "Capture anyway" sends the same capture again, allowed; "Cancel",
	// Escape and a click on the backdrop send nothing more. Every path that
	// captures (the capture button, a retake, "Retake the last opening" and
	// "Capture another here") opens this one dialog, over anything open on
	// the screen, the image window included.
	//
	// Version: 0.4.0

	import { m } from '$lib/i18n';
	import { dismissible, toBody, trapFocus } from '$lib/dialog';
	import type { LensAfSide } from '$lib/lens-af';

	let { side, onAnswer }: { side: LensAfSide; onAnswer: (anyway: boolean) => void } = $props();

	let both = $derived(side === 'both');
</script>

<div
	class="af-backdrop"
	data-lens-af
	use:toBody
	use:dismissible={{ onDismiss: () => onAnswer(false) }}
>
	<div
		class="af-confirm dialog-fit"
		role="dialog"
		aria-modal="true"
		tabindex="-1"
		aria-labelledby="lens-af-title"
		aria-describedby="lens-af-body"
		use:trapFocus
	>
		<h3 class="af-title" id="lens-af-title">{$m.lv_af_title(both)}</h3>
		<div id="lens-af-body">
			<p class="af-body">{$m.lv_af_body(side)}</p>
			<p class="af-body">{$m.lv_af_fix(both)}</p>
		</div>
		<div class="af-actions">
			<button class="btn btn-ghost" onclick={() => onAnswer(false)}>{$m.common_cancel}</button>
			<button class="btn btn-primary" onclick={() => onAnswer(true)}
				>{$m.lv_af_capture_anyway}</button
			>
		</div>
	</div>
</div>

<style>
	/* Over the capture screen and anything open on it, as the colour card
	   step's skip confirmation (ColourCardStep.svelte), whose layout this
	   follows. */
	.af-backdrop {
		position: fixed;
		inset: 0;
		background-color: rgba(0, 0, 0, 0.6);
		display: flex;
		align-items: center;
		justify-content: center;
		z-index: 1010;
		padding: 24px;
	}
	.af-confirm {
		display: flex;
		flex-direction: column;
		gap: 12px;
		background-color: var(--color-surface-alt);
		border: 1px solid var(--border-color);
		border-radius: var(--radius-xl);
		padding: 20px 24px;
		width: 100%;
		max-width: 480px;
		box-shadow: var(--shadow-lg);
	}
	.af-title {
		margin: 0;
		font-size: var(--text-h4);
		font-weight: var(--fw-bold);
		color: var(--color-light);
	}
	.af-body {
		margin: 0 0 8px;
		font-size: var(--text-base);
		line-height: 1.45;
		color: var(--color-light);
	}
	.af-body:last-child {
		margin-bottom: 0;
	}
	.af-actions {
		display: flex;
		justify-content: flex-end;
		flex-wrap: wrap;
		gap: 10px;
	}
	.af-actions .btn {
		min-height: var(--touch-target-min);
	}
</style>
