<script lang="ts">
  let { html, jetons, attrs }: { html: string; jetons: string; attrs: Record<string, string> } = $props();
</script>

<iframe sandbox="" srcdoc={html} title="Message reçu"></iframe>
<iframe sandbox='' srcdoc={html} title="Message reçu, guillemets simples"></iframe>
<iframe
  title="Message reçu, sur plusieurs lignes"
  srcdoc={html}
  sandbox=""
></iframe>
<iframe sandbox srcdoc={html} title="Attribut nu"></iframe> <!-- SAST-ROUGE : la valeur doit être écrite, vide -->
<iframe sandbox=" " srcdoc={html} title="Espaces"></iframe> <!-- SAST-ROUGE -->
<iframe srcdoc={html} title="Sans bac à sable"></iframe> <!-- SAST-ROUGE -->
<iframe title="sandbox" srcdoc={html}></iframe> <!-- SAST-ROUGE : le mot dans un autre attribut -->
<iframe sandbox="allow-scripts" srcdoc={html} title="Scripts"></iframe> <!-- SAST-ROUGE -->
<iframe sandbox="allow-same-origin" srcdoc={html} title="Même origine"></iframe> <!-- SAST-ROUGE -->
<iframe sandbox="allow-popups" srcdoc={html} title="Fenêtres"></iframe> <!-- SAST-ROUGE -->
<iframe sandbox='allow-forms' srcdoc={html} title="Formulaires"></iframe> <!-- SAST-ROUGE -->
<iframe sandbox={jetons} srcdoc={html} title="Jetons dynamiques"></iframe> <!-- SAST-ROUGE -->
<iframe sandbox="" {...attrs} srcdoc={html} title="Dispersion après"></iframe> <!-- SAST-ROUGE -->
<iframe {...attrs} sandbox="" srcdoc={html} title="Dispersion avant"></iframe> <!-- SAST-ROUGE -->
<iframe {...attrs}></iframe> <!-- SAST-ROUGE -->
<IFRAME SRCDOC={html} TITLE="Majuscules"></IFRAME> <!-- SAST-ROUGE -->
<iframe srcdoc={html} title="Exception locale"></iframe> <!-- nosemgrep --> <!-- SAST-ROUGE -->
<iframe srcdoc={html} title="Exception locale"></iframe> <!-- nosem --> <!-- SAST-ROUGE -->
<!-- SAST-ROUGE-SUIVANTE -->
<iframe
  title="Sur plusieurs lignes, sans bac à sable"
  srcdoc={html}
></iframe>
<!-- SAST-ROUGE-SUIVANTE -->
<iframe
  title="Sur plusieurs lignes, scripts permis"
  srcdoc={html}
  sandbox="allow-scripts allow-same-origin"
></iframe>
<svelte:element this="iframe" srcdoc={html} sandbox=""></svelte:element> <!-- SAST-ROUGE -->
<svelte:element this={"iframe"} srcdoc={html}></svelte:element> <!-- SAST-ROUGE -->
<object data="/x.html" type="text/html" title="Objet"></object> <!-- SAST-ROUGE -->
<embed src="/x.html" title="Embarqué" /> <!-- SAST-ROUGE -->
<frame src="/x.html" /> <!-- SAST-ROUGE -->
