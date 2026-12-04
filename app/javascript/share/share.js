// Partage : le partage du téléphone (Web Share API) et « Copier le lien ». Rien n'est chargé
// d'ailleurs ; sans ces fonctions du navigateur, les liens simples restent. Sans dépendance :
// testé par Node seul (test/javascript/share_test.mjs).

// Ce que le téléphone peut partager : titre, texte et lien, ou rien.
export function canShare(nav) {
  return !!nav && typeof nav.share === "function"
}

// Ouvre le partage du téléphone. "shared", "cancelled" (la personne a refusé : ce n'est pas une
// erreur) ou "failed".
export async function shareData(nav, data) {
  try {
    await nav.share(data)
    return "shared"
  } catch (error) {
    return error && error.name === "AbortError" ? "cancelled" : "failed"
  }
}

// Copie le lien : le presse-papiers du navigateur, sinon la sélection du champ et
// document.execCommand("copy"). true si la copie a eu lieu.
export async function copyText(text, { clipboard, field, doc }) {
  if (clipboard && typeof clipboard.writeText === "function") {
    try {
      await clipboard.writeText(text)
      return true
    } catch {
      // Refusé (page non sécurisée, permission) : repli sur la sélection.
    }
  }
  if (!field || !doc || typeof doc.execCommand !== "function") return false
  field.focus()
  field.select()
  try {
    return !!doc.execCommand("copy")
  } catch {
    return false
  }
}
