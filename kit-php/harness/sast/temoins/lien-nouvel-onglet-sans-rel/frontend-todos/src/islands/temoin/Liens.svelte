<script lang="ts">
  let { u, attrs }: { u: string; attrs: Record<string, string> } = $props();
</script>

<a href={u} target="_blank" rel="noopener noreferrer">Muet</a>
<a href={u} target="_blank" rel="noreferrer noopener">Muet, autre ordre</a>
<a href={u} target="_blank" rel="external noopener noreferrer">Muet, trois jetons</a>
<a rel="noopener noreferrer" href={u} target="_blank">Muet, rel avant target</a>
<a href={u} target="_self">Muet, même onglet</a>
<a href={u}>Muet, sans cible</a>
<a href={u} target="_blank">Sans rel</a> <!-- SAST-ROUGE -->
<a href={u} target="_blank" rel="noopener">noopener seul</a> <!-- SAST-ROUGE -->
<a href={u} target="_blank" rel="noreferrer">noreferrer seul</a> <!-- SAST-ROUGE -->
<a href={u} target='_blank'>Guillemets simples</a> <!-- SAST-ROUGE -->
<a href={u} target={"_blank"}>Expression</a> <!-- SAST-ROUGE -->
<A HREF={u} TARGET="_BLANK">Majuscules</A> <!-- SAST-ROUGE -->
<a {...attrs} target="_blank">Dispersion</a> <!-- SAST-ROUGE -->
<!-- SAST-ROUGE-SUIVANTE -->
<a
  href={u}
  target="_blank"
>Sur plusieurs lignes</a>
