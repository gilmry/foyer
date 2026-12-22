// Le seul module qui touche le réseau : la règle l'exclut, ce témoin reste muet.
export const appeler: typeof fetch = (u, i) => fetch(u, i);
