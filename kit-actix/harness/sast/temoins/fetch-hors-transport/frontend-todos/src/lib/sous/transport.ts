// Un autre fichier nommé transport.ts, ailleurs : il n'est pas le transport.
export const appeler = (u: string) => fetch(u); // SAST-ROUGE
