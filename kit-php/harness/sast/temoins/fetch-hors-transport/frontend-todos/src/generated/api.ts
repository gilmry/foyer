// Le client généré passe par le transport ; un appel réseau direct qui y apparaît rougit aussi.
export const brut = (u: string) => fetch(u); // SAST-ROUGE
