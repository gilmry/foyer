export function cadre(html: string, u: string, liste: Array<object>): HTMLElement {
  const c = document.createElement("iframe"); // SAST-ROUGE
  document.createElement("IFRAME"); // SAST-ROUGE
  document.createElement(`iframe`); // SAST-ROUGE
  (c as HTMLIFrameElement).srcdoc = html; // SAST-ROUGE
  c.setAttribute("srcdoc", html); // SAST-ROUGE
  c.setAttribute("sandbox", "allow-scripts"); // SAST-ROUGE
  (c as HTMLIFrameElement).sandbox.add("allow-scripts"); // SAST-ROUGE
  (c as HTMLIFrameElement).sandbox.value = "allow-scripts"; // SAST-ROUGE
  c.removeAttribute("sandbox"); // SAST-ROUGE
  const gabarit = `<iframe src="${u}"></iframe>`; // SAST-ROUGE
  c.setAttribute("title", "Message");
  return liste.length ? c : document.createElement("div");
}
