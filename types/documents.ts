export interface DocumentFolder {
  id: number
  name: string
  systemKey: string
  parentId: number | null
  accessRole: "all" | "admin" | "user"
  itemCount: number
  createdAt: string
  updatedAt: string
}

export interface ManagedDocument {
  id: number
  folderId: number
  fileId: number
  name: string
  description: string | null
  isStarred: boolean
  size: number
  contentType: string
  updatedBy: string
  createdAt: string
  updatedAt: string
}

export interface DocumentBreadcrumb { id: number; name: string }

export interface DocumentListing {
  folders: DocumentFolder[]
  documents: ManagedDocument[]
  breadcrumbs: DocumentBreadcrumb[]
  currentFolderId: number | null
  scope: string
}
