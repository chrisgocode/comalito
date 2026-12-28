export const photoSizes = ['large', 'small'] as const
export type PhotoSize = (typeof photoSizes)[number]

export const photoFolder = (userId: string) => `photos/${userId}/`
export const photoKey = (userId: string, photoId: string, size: PhotoSize) =>
  `${photoFolder(userId)}${photoId}/${size}`
