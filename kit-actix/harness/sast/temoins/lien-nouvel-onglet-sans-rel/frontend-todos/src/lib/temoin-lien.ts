export function ouvrir(a: HTMLAnchorElement, u: string): void {
  window.open(u, "_blank", "noopener,noreferrer");
  a.target = "_self";
  a.target = "_blank"; // SAST-ROUGE
  window.open(u); // SAST-ROUGE
  window.open(u, "_blank"); // SAST-ROUGE
}
