export function poser(el: HTMLElement, texte: string): void {
  el.innerHTML = texte; // SAST-ROUGE
}
