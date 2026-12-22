export function poser(el: HTMLElement, cadre: HTMLIFrameElement, texte: string): void {
  el.textContent = texte;
  el.innerText = texte;
  el.innerHTML = texte; // SAST-ROUGE
  el.innerHTML = texte; // nosemgrep SAST-ROUGE
  el.innerHTML = texte; // noopengrep SAST-ROUGE
  el.outerHTML = texte; // SAST-ROUGE
  el.insertAdjacentHTML("beforeend", texte); // SAST-ROUGE
  document.write(texte); // SAST-ROUGE
  document.writeln(texte); // SAST-ROUGE
  cadre.contentDocument?.write(texte); // SAST-ROUGE
  cadre.contentDocument!.write(texte); // SAST-ROUGE
  document.createRange().createContextualFragment(texte); // SAST-ROUGE
  new DOMParser().parseFromString(texte, "text/html"); // SAST-ROUGE
  el.setHTMLUnsafe(texte); // SAST-ROUGE
  Document.parseHTMLUnsafe(texte); // SAST-ROUGE
  el["innerHTML"] = texte; // SAST-ROUGE
  Object.assign(el, { innerHTML: texte }); // SAST-ROUGE
}
