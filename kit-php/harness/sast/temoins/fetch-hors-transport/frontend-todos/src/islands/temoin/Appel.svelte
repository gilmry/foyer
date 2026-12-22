<script lang="ts">
  let { adresse }: { adresse: string } = $props();
  $effect(() => {
    fetch(adresse); // SAST-ROUGE
  });
</script>

<p>{adresse}</p>
