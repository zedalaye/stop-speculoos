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
// n'en garderait que la première image. Sauf au-delà de la limite de pixels (info, voir
// imageInfo), qui ferait refuser n'importe quelle image : réduire est alors la seule issue.
export function worthReducing(file, info = null, limits = null) {
  if (isHeic(file)) return true
  if (tooManyPixels(info, limits)) return true
  if (/^image\/webp$/i.test(file.type)) return false
  return file.size > REDUCE_ABOVE_BYTES
}

// Format et dimensions lus dans l'en-tête du fichier (bytes : ses premiers octets), sans le
// décoder : un navigateur de téléphone peut ne décoder qu'une version réduite d'une très grande
// image, et en donner alors les dimensions réduites. null si le format n'est pas reconnu.
// Les dimensions sont celles du fichier, avant l'orientation EXIF.
export const HEADER_BYTES = 512 * 1024

export function imageInfo(bytes) {
  const at = (index) => bytes[index] ?? 0
  const big16 = (index) => at(index) << 8 | at(index + 1)
  const little16 = (index) => at(index) | at(index + 1) << 8
  const little24 = (index) => little16(index) | at(index + 2) << 16
  const text = (index, length) => String.fromCharCode(...Array.from({ length }, (_, offset) => at(index + offset)))
  const info = (format, width, height) => (width > 0 && height > 0 ? { format, width, height } : null)

  if (at(0) === 0xFF && at(1) === 0xD8 && at(2) === 0xFF) return jpegInfo(bytes, at, big16, info)
  if (text(0, 8) === "\x89PNG\r\n\x1A\n" && text(12, 4) === "IHDR") {
    const big32 = (index) => (big16(index) * 65536) + big16(index + 2)
    return info("png", big32(16), big32(20))
  }
  if (text(0, 4) === "RIFF" && text(8, 4) === "WEBP") {
    const chunk = text(12, 4)
    if (chunk === "VP8X") return info("webp", 1 + little24(24), 1 + little24(27))
    if (chunk === "VP8L" && at(20) === 0x2F) {
      return info("webp", 1 + (((at(22) & 0x3F) << 8) | at(21)), 1 + (((at(24) & 0x0F) << 10) | (at(23) << 2) | ((at(22) & 0xC0) >> 6)))
    }
    if (chunk === "VP8 ") return info("webp", little16(26) & 0x3FFF, little16(28) & 0x3FFF)
  }
  return null
}

// Parcourt les segments jusqu'au premier SOF (début d'image), qui donne les dimensions, et dit si
// l'image est progressive : sa limite de pixels est plus basse.
const PROGRESSIVE = [0xC2, 0xC6, 0xCA, 0xCE]
function jpegInfo(bytes, at, big16, info) {
  let index = 2
  while (index + 9 < bytes.length) {
    if (at(index) !== 0xFF) return null
    const marker = at(index + 1)
    if (marker === 0xFF) { index++; continue } // octet de remplissage
    if (marker === 0x01 || (marker >= 0xD0 && marker <= 0xD7)) { index += 2; continue } // sans longueur
    if (marker >= 0xC0 && marker <= 0xCF && ![0xC4, 0xC8, 0xCC].includes(marker)) {
      const found = info("jpeg", big16(index + 7), big16(index + 5))
      return found && PROGRESSIVE.includes(marker) ? { ...found, progressive: true } : found
    }
    if (marker === 0xD9 || marker === 0xDA) return null // fin, ou données sans SOF avant
    index += 2 + big16(index + 2)
  }
  return null
}

// limits : { jpeg, progressive, other }, en pixels, ceux du serveur.
export function maxPixels(info, limits) {
  if (info.format !== "jpeg") return limits.other
  return info.progressive ? limits.progressive : limits.jpeg
}

export function tooManyPixels(info, limits) {
  if (!info || !limits) return false
  return info.width * info.height > maxPixels(info, limits)
}

export async function readImageInfo(file) {
  try {
    return imageInfo(new Uint8Array(await file.slice(0, HEADER_BYTES).arrayBuffer()))
  } catch {
    return null
  }
}

export function reducedName(name) {
  return `${name.replace(/\.[^./\\]*$/, "") || "photo"}.jpg`
}

// Renvoie le fichier réduit, ou l'original s'il n'y a rien à gagner. Lève une erreur si
// l'image ne se décode pas ou ne s'écrit pas : l'appelant garde alors l'original.
//
// Trois façons de dessiner l'image réduite, essayées l'une après l'autre : un navigateur de
// téléphone peut échouer sur une photo de 50 mégapixels ou plus (mémoire, taille maximale d'une
// texture du processeur graphique) avec l'une et réussir avec une autre.
export async function reduceImage(file, { maxSide, quality }, doc = document) {
  const { image, release } = await decode(file, doc)
  try {
    const width = image.naturalWidth
    const height = image.naturalHeight
    const target = fitWithin(width, height, maxSide)
    if (!target) throw new Error("image vide")

    const steps = halvingSteps(width, height, target)
    const ways = [
      () => draw(image, steps, doc),
      () => drawBitmap(file, target, doc),
      () => draw(image, steps, doc, { willReadFrequently: true }) // canvas en mémoire, sans le processeur graphique
    ]
    const blob = await firstSuccess(ways.map((way) => async () => {
      const canvas = await way()
      try {
        return await toBlob(canvas, quality)
      } finally {
        canvas.width = 0 // libère la mémoire (Safari)
      }
    }))

    const alreadySmall = Math.max(width, height) <= maxSide
    if (alreadySmall && !isHeic(file) && blob.size >= file.size) return file
    return new File([blob], reducedName(file.name), { type: OUTPUT_TYPE, lastModified: file.lastModified })
  } finally {
    release()
  }
}

async function firstSuccess(attempts) {
  let failure
  for (const attempt of attempts) {
    try {
      return await attempt()
    } catch (error) {
      failure = error
    }
  }
  throw failure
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
function draw(image, steps, doc, attributes = {}) {
  let source = image
  let canvas
  try {
    steps.forEach((step, index) => {
      const next = doc.createElement("canvas")
      next.width = step.width
      next.height = step.height
      const context = next.getContext("2d", attributes)
      if (!context) throw new Error("canvas indisponible")
      if (index === 0) whiten(context, step)
      context.imageSmoothingEnabled = true
      context.imageSmoothingQuality = "high"
      context.drawImage(source, 0, 0, step.width, step.height)
      if (canvas) canvas.width = 0
      canvas = next
      source = next
    })
  } catch (error) {
    if (canvas) canvas.width = 0
    throw error
  }
  return canvas
}

// Le navigateur décode et réduit l'image en une fois, hors du canvas, orientation EXIF appliquée
// avant la réduction (un navigateur qui ne connaît pas "from-image" lève une erreur) et couleurs
// converties (colorSpaceConversion par défaut).
async function drawBitmap(file, target, doc) {
  const bitmap = await createImageBitmap(file, {
    resizeWidth: target.width, resizeHeight: target.height, resizeQuality: "high", imageOrientation: "from-image"
  })
  try {
    if (bitmap.width !== target.width || bitmap.height !== target.height) throw new Error("dimensions inattendues")
    const canvas = doc.createElement("canvas")
    canvas.width = target.width
    canvas.height = target.height
    const context = canvas.getContext("2d")
    if (!context) throw new Error("canvas indisponible")
    whiten(context, target)
    context.drawImage(bitmap, 0, 0)
    return canvas
  } finally {
    bitmap.close()
  }
}

function whiten(context, size) {
  context.fillStyle = "#fff"
  context.fillRect(0, 0, size.width, size.height)
}

function toBlob(canvas, quality) {
  return new Promise((resolve, reject) => {
    canvas.toBlob((blob) => {
      if (blob && blob.type === OUTPUT_TYPE) resolve(blob)
      else reject(new Error("écriture impossible"))
    }, OUTPUT_TYPE, quality)
  })
}
