// Réduit une photo dans le navigateur avant l'envoi : le serveur la réduit de toute façon, mais
// les téléphones récents en produisent de 5 à 12 Mo. C'est un confort et jamais une protection :
// le serveur revérifie tout. Au moindre échec, la photo d'origine est conservée.

export const REDUCE_ABOVE_BYTES = 1_000_000
export const OUTPUT_TYPE = "image/jpeg" // Safari ne sait pas écrire du WebP : il rendrait du PNG

const HEIC = /\.hei[cf]$/i

export function isHeic(file) {
  return HEIC.test(file.name) || /^image\/hei[cf]/i.test(file.type)
}

// Taille de l'image réduite, sans jamais l'agrandir, proportions conservées.
export function fitWithin(width, height, maxSide) {
  const longest = Math.max(width, height)
  if (!(longest > 0)) return null
  if (longest <= maxSide) return { width, height }

  const scale = maxSide / longest
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) }
}

// Dimensions successives d'une réduction par moitiés : une seule étape de plus de moitié
// donne une image crénelée.
export function halvingSteps(width, height, target) {
  const steps = []
  let current = { width, height }
  while (current.width > target.width || current.height > target.height) {
    current = {
      width: Math.max(target.width, Math.ceil(current.width / 2)),
      height: Math.max(target.height, Math.ceil(current.height / 2))
    }
    steps.push(current)
  }
  return steps.length ? steps : [target]
}

// Les WebP sont laissés au serveur : une animation y serait refusée, alors qu'une réduction
// n'en garderait que la première image.
export function worthReducing(file) {
  if (isHeic(file)) return true
  if (/^image\/webp$/i.test(file.type)) return false
  return file.size > REDUCE_ABOVE_BYTES
}

export function reducedName(name) {
  return `${name.replace(/\.[^./\\]*$/, "") || "photo"}.jpg`
}

// Renvoie le fichier réduit, ou l'original s'il n'y a rien à gagner. Lève une erreur si
// l'image ne se décode pas ou ne s'écrit pas : l'appelant garde alors l'original.
export async function reduceImage(file, { maxSide, quality }, doc = document) {
  const { image, release } = await decode(file, doc)
  try {
    const width = image.naturalWidth
    const height = image.naturalHeight
    const target = fitWithin(width, height, maxSide)
    if (!target) throw new Error("image vide")

    const canvas = draw(image, halvingSteps(width, height, target), doc)
    const blob = await toBlob(canvas, quality)
    canvas.width = 0 // libère la mémoire (Safari)

    const alreadySmall = Math.max(width, height) <= maxSide
    if (alreadySmall && !isHeic(file) && blob.size >= file.size) return file
    return new File([blob], reducedName(file.name), { type: OUTPUT_TYPE, lastModified: file.lastModified })
  } finally {
    release()
  }
}

// <img> applique l'orientation EXIF et le profil de couleurs de l'image, ce qu'on ne peut pas
// garantir de createImageBitmap sur les anciens Safari.
function decode(file, doc) {
  const url = URL.createObjectURL(file)
  const image = doc.createElement("img")
  const release = () => {
    image.removeAttribute("src")
    URL.revokeObjectURL(url)
  }
  return new Promise((resolve, reject) => {
    image.onload = () => resolve({ image, release })
    image.onerror = () => {
      release()
      reject(new Error("image illisible"))
    }
    image.src = url
  })
}

// Fond blanc : le JPEG n'a pas de transparence. Le canvas est en sRGB, le navigateur y convertit
// les couleurs d'une photo Display P3.
function draw(image, steps, doc) {
  let source = image
  let canvas
  steps.forEach((step, index) => {
    const next = doc.createElement("canvas")
    next.width = step.width
    next.height = step.height
    const context = next.getContext("2d")
    if (!context) throw new Error("canvas indisponible")
    if (index === 0) {
      context.fillStyle = "#fff"
      context.fillRect(0, 0, step.width, step.height)
    }
    context.imageSmoothingEnabled = true
    context.imageSmoothingQuality = "high"
    context.drawImage(source, 0, 0, step.width, step.height)
    if (canvas) canvas.width = 0
    canvas = next
    source = next
  })
  return canvas
}

function toBlob(canvas, quality) {
  return new Promise((resolve, reject) => {
    canvas.toBlob((blob) => {
      if (blob && blob.type === OUTPUT_TYPE) resolve(blob)
      else reject(new Error("écriture impossible"))
    }, OUTPUT_TYPE, quality)
  })
}
