<script lang="ts">
  let { texte }: { texte: string } = $props();
</script>

<p>{texte}</p>
<p>Le motif @html n'est pas une balise.</p>
<p>{@html texte}</p> <!-- SAST-ROUGE -->
<p>{ @html texte}</p> <!-- SAST-ROUGE -->
<p>{	@html texte}</p> <!-- SAST-ROUGE : tabulation -->
<p>{   @html texte}</p> <!-- SAST-ROUGE : plusieurs espaces -->
<!-- SAST-ROUGE-SUIVANTE : accolade puis saut de ligne -->
<p>{
  @html texte}</p>
<!-- nosemgrep -->
<p>{@html texte}</p> <!-- SAST-ROUGE : exception locale ignorée -->
<p>{@html texte}</p> <!-- nosemgrep: svelte-html-brut --> <!-- SAST-ROUGE -->
<p>{@html texte}</p> <!-- nosem --> <!-- SAST-ROUGE -->
<p>{@html texte}</p> <!-- noopengrep --> <!-- SAST-ROUGE -->
<div contenteditable="true" bind:innerHTML={texte}></div> <!-- SAST-ROUGE -->
