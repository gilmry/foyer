export const poser = (el, texte) => {
  el.textContent = texte;
  el.innerHTML = texte; // SAST-ROUGE
};
