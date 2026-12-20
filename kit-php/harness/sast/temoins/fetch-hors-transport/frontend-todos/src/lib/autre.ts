import { refetch, prefetch } from "./cache";
import { creer } from "./client";

export async function lire(u: string, nom: string): Promise<Response> {
  refetch(u);
  prefetch(u);
  const priorite = { fetchPriority: "high" };
  await import("./module-litteral");
  creer(priorite);
  return fetch(u); // SAST-ROUGE
}
export const canal = globalThis.fetch; // SAST-ROUGE
export const fenetre = (u: string) => window.fetch(u); // SAST-ROUGE
export const soi = (u: string) => self.fetch(u); // SAST-ROUGE
export const crochets = (u: string) => window["fetch"](u); // SAST-ROUGE
export const global = globalThis['fetch']; // SAST-ROUGE
export const { fetch: f } = window; // SAST-ROUGE
export const xhr = new XMLHttpRequest(); // SAST-ROUGE
export const balise = (u: string) => navigator.sendBeacon(u); // SAST-ROUGE
export const flux = (u: string) => new EventSource(u); // SAST-ROUGE
export const socle = (u: string) => new WebSocket(u); // SAST-ROUGE
export const ouvrier = (u: string) => new Worker(u); // SAST-ROUGE
export const partage = (u: string) => new SharedWorker(u); // SAST-ROUGE
export const dynamique = (u: string) => import(u); // SAST-ROUGE
export const gabarit = (n: string) => import(`./${n}`); // SAST-ROUGE
