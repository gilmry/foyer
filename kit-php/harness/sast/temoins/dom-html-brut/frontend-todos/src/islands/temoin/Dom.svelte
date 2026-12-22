<script lang="ts">
  let { texte }: { texte: string } = $props();
  let boite: HTMLElement;
  $effect(() => {
    boite.innerHTML = texte; // SAST-ROUGE
  });
</script>

<div bind:this={boite}>{texte}</div>
