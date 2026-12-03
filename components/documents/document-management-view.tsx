"use client"

import { useCallback, useEffect, useMemo, useRef, useState } from "react"
import Link from "next/link"
import {
  AlertTriangle, ArrowDownToLine, ArrowLeft, ChevronRight, Clock3, File, FileArchive, FileImage,
  FileSpreadsheet, FileText, Files, Folder, FolderLock, Grid2X2, Home, LayoutList, Loader2, MoreHorizontal,
  Pencil, Plus, Search, ShieldCheck, Star, Trash2, Upload, X,
} from "lucide-react"
import axiosInstance from "@/lib/axios-config"
import { useUser } from "@/context/UserContext"
import type { DocumentFolder, DocumentListing, ManagedDocument } from "@/types/documents"

const emptyListing: DocumentListing = { folders: [], documents: [], breadcrumbs: [], currentFolderId: null, scope: "folder" }

export function DocumentManagementView() {
  const { user } = useUser()
  const [listing, setListing] = useState<DocumentListing>(emptyListing)
  const [folderId, setFolderId] = useState<number | null>(null)
  const [scope, setScope] = useState<"folder" | "recent" | "starred">("folder")
  const [query, setQuery] = useState("")
  const [debouncedQuery, setDebouncedQuery] = useState("")
  const [view, setView] = useState<"list" | "grid">("list")
  const [loading, setLoading] = useState(true)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState("")
  const [folderModal, setFolderModal] = useState<DocumentFolder | "new" | null>(null)
  const [documentModal, setDocumentModal] = useState<ManagedDocument | null>(null)
  const [menuId, setMenuId] = useState<string | null>(null)
  const uploadRef = useRef<HTMLInputElement>(null)
  const replaceRef = useRef<HTMLInputElement>(null)
  const replacingId = useRef<number | null>(null)

  useEffect(() => { const timer = window.setTimeout(() => setDebouncedQuery(query.trim()), 250); return () => window.clearTimeout(timer) }, [query])

  const load = useCallback(async () => {
    setLoading(true); setError("")
    try {
      const params = debouncedQuery ? { q: debouncedQuery } : scope === "folder" ? { folderId: folderId ?? undefined } : { scope }
      const response = await axiosInstance.get("/documents", { params })
      setListing(response.data?.result ?? emptyListing)
    } catch (e: unknown) { setError(message(e, "Could not load the document workspace.")) }
    finally { setLoading(false) }
  }, [folderId, scope, debouncedQuery])

  useEffect(() => { void load() }, [load])

  const title = debouncedQuery ? `Search results for “${debouncedQuery}”` : scope === "recent" ? "Recent documents" : scope === "starred" ? "Starred documents" : listing.breadcrumbs.at(-1)?.name ?? "All workspaces"
  const canUpload = scope === "folder" && folderId != null && !debouncedQuery

  const navigateFolder = (id: number | null) => { setFolderId(id); setScope("folder"); setQuery(""); setMenuId(null) }
  const changeScope = (next: "folder" | "recent" | "starred") => { setScope(next); if (next !== "folder") setQuery(""); setMenuId(null) }

  const upload = async (files: FileList | null, replaceId?: number) => {
    const file = files?.[0]
    if (!file || (!replaceId && folderId == null)) return
    setBusy(true); setError("")
    try {
      const data = new FormData(); data.append("file", file)
      await axiosInstance.post(replaceId ? `/documents/${replaceId}/replace` : `/documents/folders/${folderId}/files`, data, { headers: { "Content-Type": "multipart/form-data" } })
      await load()
    } catch (e: unknown) { setError(message(e, "Could not upload this file.")) }
    finally { setBusy(false); if (uploadRef.current) uploadRef.current.value = ""; if (replaceRef.current) replaceRef.current.value = "" }
  }

  const download = async (document: ManagedDocument) => {
    setBusy(true); setError("")
    try {
      const response = await axiosInstance.get(`/documents/${document.id}/download`, { responseType: "blob" })
      const url = URL.createObjectURL(response.data); const anchor = window.document.createElement("a")
      anchor.href = url; anchor.download = document.name; anchor.click(); URL.revokeObjectURL(url)
    } catch (e: unknown) { setError(message(e, "Could not download this file.")) }
    finally { setBusy(false); setMenuId(null) }
  }

  const toggleStar = async (document: ManagedDocument) => {
    try { await axiosInstance.post(`/documents/${document.id}/star`, { isStarred: !document.isStarred }); await load() }
    catch (e: unknown) { setError(message(e, "Could not update this favorite.")) }
  }

  const removeDocument = async (document: ManagedDocument) => {
    if (!window.confirm(`Delete “${document.name}”? This cannot be undone.`)) return
    try { await axiosInstance.delete(`/documents/${document.id}`); await load() }
    catch (e: unknown) { setError(message(e, "Could not delete this document.")) }
  }

  const removeFolder = async (folder: DocumentFolder) => {
    if (!window.confirm(`Delete the empty folder “${folder.name}”?`)) return
    try { await axiosInstance.delete(`/documents/folders/${folder.id}`); await load() }
    catch (e: unknown) { setError(message(e, "Only empty folders can be deleted.")) }
  }

  return (
    <main className="min-h-svh bg-[#f4f5f7] text-[#172b4d]" onClick={() => setMenuId(null)}>
      <div className="flex min-h-svh">
        <aside className="hidden w-64 shrink-0 flex-col bg-[#172b4d] text-white lg:flex">
          <div className="flex items-center gap-3 border-b border-white/10 px-6 py-6"><div className="flex size-10 items-center justify-center rounded-xl bg-[#8777d9]"><Files className="size-5" /></div><div><p className="font-bold">Sepehr Documents</p><p className="text-xs text-slate-300">Shared team workspace</p></div></div>
          <nav className="space-y-1 p-4">
            <SideButton active={scope === "folder"} icon={Folder} label="All files" onClick={() => navigateFolder(null)} />
            <SideButton active={scope === "recent"} icon={Clock3} label="Recent" onClick={() => changeScope("recent")} />
            <SideButton active={scope === "starred"} icon={Star} label="Starred" onClick={() => changeScope("starred")} />
          </nav>
          <div className="mx-4 mt-2 rounded-lg border border-white/10 bg-white/5 p-3 text-xs leading-5 text-slate-300"><ShieldCheck className="mb-2 size-4 text-[#b8acf6]" />Folders are shown according to your role. Administrators can create and restrict subsystem sections.</div>
          <div className="mt-auto border-t border-white/10 p-4"><Link href="/dashboard" className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm text-slate-300 hover:bg-white/10 hover:text-white"><ArrowLeft className="size-4" /> Dashboard chooser</Link></div>
        </aside>

        <div className="min-w-0 flex-1">
          <header className="sticky top-0 z-20 border-b border-[#dfe1e6] bg-white">
            <div className="flex flex-wrap items-center justify-between gap-3 px-4 py-4 sm:px-7">
              <div><div className="flex items-center gap-2 lg:hidden"><Files className="size-5 text-[#6554c0]" /><span className="font-bold">Sepehr Documents</span></div><h1 className="mt-1 text-2xl font-bold">{title}</h1><p className="text-sm text-[#626f86]">{listing.folders.length} folders · {listing.documents.length} documents</p></div>
              <div className="flex items-center gap-2">
                <input ref={uploadRef} type="file" className="hidden" onChange={event => void upload(event.target.files)} />
                <input ref={replaceRef} type="file" className="hidden" onChange={event => void upload(event.target.files, replacingId.current ?? undefined)} />
                {(folderId != null || user?.role === "admin") && scope === "folder" && !debouncedQuery && <button onClick={event => { event.stopPropagation(); setFolderModal("new") }} className="inline-flex items-center gap-2 rounded-lg border border-[#dfe1e6] bg-white px-3 py-2.5 text-sm font-semibold hover:bg-[#f1f2f4]"><Plus className="size-4" /> New folder</button>}
                <button disabled={!canUpload || busy} onClick={event => { event.stopPropagation(); uploadRef.current?.click() }} className="inline-flex items-center gap-2 rounded-lg bg-[#0c66e4] px-4 py-2.5 text-sm font-semibold text-white hover:bg-[#0055cc] disabled:cursor-not-allowed disabled:opacity-45">{busy ? <Loader2 className="size-4 animate-spin" /> : <Upload className="size-4" />} Upload</button>
              </div>
            </div>
            <div className="flex items-center gap-2 overflow-x-auto border-t border-[#f1f2f4] px-4 py-2 sm:px-7">
              <button onClick={() => navigateFolder(null)} className="rounded p-1.5 text-[#44546f] hover:bg-[#f1f2f4]" title="All workspaces"><Home className="size-4" /></button>
              {listing.breadcrumbs.map(crumb => <div key={crumb.id} className="flex shrink-0 items-center gap-2"><ChevronRight className="size-4 text-[#8993a4]" /><button onClick={() => navigateFolder(crumb.id)} className="rounded px-2 py-1 text-sm font-medium hover:bg-[#f1f2f4]">{crumb.name}</button></div>)}
            </div>
          </header>

          <div className="border-b border-[#dfe1e6] bg-white px-4 py-3 sm:px-7"><div className="flex flex-wrap items-center gap-3">
            <label className="flex min-w-56 flex-1 items-center gap-2 rounded-lg border border-[#dfe1e6] bg-[#f7f8f9] px-3"><Search className="size-4 text-[#626f86]" /><input value={query} onChange={event => setQuery(event.target.value)} placeholder="Search folders and documents" className="h-10 w-full bg-transparent text-sm outline-none" />{query && <button onClick={() => setQuery("")}><X className="size-4" /></button>}</label>
            <div className="flex rounded-lg border border-[#dfe1e6] p-1"><ViewButton active={view === "list"} icon={LayoutList} label="List" onClick={() => setView("list")} /><ViewButton active={view === "grid"} icon={Grid2X2} label="Grid" onClick={() => setView("grid")} /></div>
          </div></div>

          <section className="p-4 sm:p-7">
            {error && <div className="mb-4 flex items-center justify-between rounded-lg border border-red-200 bg-red-50 px-4 py-3 text-sm text-red-700"><span className="flex items-center gap-2"><AlertTriangle className="size-4" />{error}</span><button onClick={() => setError("")}><X className="size-4" /></button></div>}
            {loading ? <div className="flex h-72 items-center justify-center"><Loader2 className="size-8 animate-spin text-[#0c66e4]" /></div> : listing.folders.length + listing.documents.length === 0 ? <Empty searched={Boolean(debouncedQuery)} canUpload={canUpload} onUpload={() => uploadRef.current?.click()} /> : view === "grid" ? (
              <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-3 2xl:grid-cols-4">
                {listing.folders.map(folder => <FolderCard key={folder.id} folder={folder} open={() => navigateFolder(folder.id)} menuId={menuId} setMenuId={setMenuId} edit={() => setFolderModal(folder)} remove={() => void removeFolder(folder)} />)}
                {listing.documents.map(document => <DocumentCard key={document.id} document={document} menuId={menuId} setMenuId={setMenuId} download={() => void download(document)} star={() => void toggleStar(document)} edit={() => setDocumentModal(document)} replace={() => { replacingId.current = document.id; replaceRef.current?.click() }} remove={() => void removeDocument(document)} />)}
              </div>
            ) : <DocumentTable listing={listing} menuId={menuId} setMenuId={setMenuId} openFolder={navigateFolder} editFolder={setFolderModal} removeFolder={removeFolder} download={download} star={toggleStar} editDocument={setDocumentModal} replaceDocument={document => { replacingId.current = document.id; replaceRef.current?.click() }} removeDocument={removeDocument} />}
          </section>
        </div>
      </div>
      {folderModal && <FolderModal folder={folderModal === "new" ? null : folderModal} parentId={folderId} isAdmin={user?.role === "admin"} onClose={() => setFolderModal(null)} onSaved={async () => { setFolderModal(null); await load() }} />}
      {documentModal && <DocumentModal document={documentModal} onClose={() => setDocumentModal(null)} onSaved={async () => { setDocumentModal(null); await load() }} />}
    </main>
  )
}

function DocumentTable(props: { listing: DocumentListing; menuId: string | null; setMenuId: (id: string | null) => void; openFolder: (id: number) => void; editFolder: (folder: DocumentFolder) => void; removeFolder: (folder: DocumentFolder) => void; download: (document: ManagedDocument) => void; star: (document: ManagedDocument) => void; editDocument: (document: ManagedDocument) => void; replaceDocument: (document: ManagedDocument) => void; removeDocument: (document: ManagedDocument) => void }) {
  return <div className="overflow-visible rounded-xl border border-[#dfe1e6] bg-white shadow-sm"><div className="grid grid-cols-[minmax(0,2fr)_120px_180px_44px] border-b border-[#dfe1e6] bg-[#f7f8f9] px-4 py-3 text-xs font-semibold uppercase tracking-wide text-[#626f86] max-sm:grid-cols-[1fr_44px]"><span>Name</span><span className="max-sm:hidden">Size</span><span className="max-sm:hidden">Modified</span><span /></div>
    {props.listing.folders.map(folder => <div key={`f-${folder.id}`} onDoubleClick={() => props.openFolder(folder.id)} className="grid grid-cols-[minmax(0,2fr)_120px_180px_44px] items-center border-b border-[#f1f2f4] px-4 py-3 hover:bg-[#f7f8f9] max-sm:grid-cols-[1fr_44px]"><button onClick={() => props.openFolder(folder.id)} className="flex min-w-0 items-center gap-3 text-left"><FolderIcon locked={folder.accessRole !== "all"} /><span className="min-w-0"><span className="block truncate text-sm font-semibold">{folder.name}</span><span className="text-xs text-[#626f86]">{folder.itemCount} items · {accessLabel(folder.accessRole)}</span></span></button><span className="text-sm text-[#626f86] max-sm:hidden">—</span><span className="text-sm text-[#626f86] max-sm:hidden">{formatDate(folder.updatedAt)}</span><Actions id={`f-${folder.id}`} open={props.menuId === `f-${folder.id}`} setOpen={props.setMenuId} items={[{ label: "Rename & access", icon: Pencil, run: () => props.editFolder(folder) }, { label: "Delete empty folder", icon: Trash2, danger: true, run: () => props.removeFolder(folder) }]} /></div>)}
    {props.listing.documents.map(document => <div key={`d-${document.id}`} className="grid grid-cols-[minmax(0,2fr)_120px_180px_44px] items-center border-b border-[#f1f2f4] px-4 py-3 last:border-0 hover:bg-[#f7f8f9] max-sm:grid-cols-[1fr_44px]"><button onClick={() => props.download(document)} className="flex min-w-0 items-center gap-3 text-left"><FileIcon document={document} /><span className="min-w-0"><span className="flex items-center gap-1 truncate text-sm font-semibold">{document.name}{document.isStarred && <Star className="size-3 fill-amber-400 text-amber-500" />}</span><span className="block truncate text-xs text-[#626f86]">{document.updatedBy}</span></span></button><span className="text-sm text-[#626f86] max-sm:hidden">{formatBytes(document.size)}</span><span className="text-sm text-[#626f86] max-sm:hidden">{formatDate(document.updatedAt)}</span><Actions id={`d-${document.id}`} open={props.menuId === `d-${document.id}`} setOpen={props.setMenuId} items={documentActions(document, props)} /></div>)}
  </div>
}

function FolderCard({ folder, open, menuId, setMenuId, edit, remove }: { folder: DocumentFolder; open: () => void; menuId: string | null; setMenuId: (id: string | null) => void; edit: () => void; remove: () => void }) { return <article onDoubleClick={open} className="relative rounded-xl border border-[#dfe1e6] bg-white p-4 shadow-sm transition hover:border-[#85b8ff] hover:shadow-md"><div className="flex items-start justify-between"><button onClick={open} className="flex min-w-0 flex-1 items-center gap-3 text-left"><FolderIcon locked={folder.accessRole !== "all"} large /><span className="min-w-0"><span className="block truncate font-semibold">{folder.name}</span><span className="text-xs text-[#626f86]">{folder.itemCount} items</span></span></button><Actions id={`f-${folder.id}`} open={menuId === `f-${folder.id}`} setOpen={setMenuId} items={[{ label: "Rename & access", icon: Pencil, run: edit }, { label: "Delete empty folder", icon: Trash2, danger: true, run: remove }]} /></div><div className="mt-4 flex items-center justify-between border-t border-[#f1f2f4] pt-3 text-xs text-[#626f86]"><span>{accessLabel(folder.accessRole)}</span><span>{formatDate(folder.updatedAt)}</span></div></article> }

function DocumentCard({ document, menuId, setMenuId, download, star, edit, replace, remove }: { document: ManagedDocument; menuId: string | null; setMenuId: (id: string | null) => void; download: () => void; star: () => void; edit: () => void; replace: () => void; remove: () => void }) { return <article className="relative overflow-visible rounded-xl border border-[#dfe1e6] bg-white p-4 shadow-sm transition hover:border-[#85b8ff] hover:shadow-md"><div className="flex items-start justify-between"><button onClick={download} className="flex min-w-0 flex-1 items-center gap-3 text-left"><FileIcon document={document} large /><span className="min-w-0"><span className="block truncate font-semibold">{document.name}</span><span className="text-xs text-[#626f86]">{formatBytes(document.size)}</span></span></button><Actions id={`d-${document.id}`} open={menuId === `d-${document.id}`} setOpen={setMenuId} items={[{ label: document.isStarred ? "Remove star" : "Add to starred", icon: Star, run: star }, { label: "Download", icon: ArrowDownToLine, run: download }, { label: "Rename & details", icon: Pencil, run: edit }, { label: "Replace file", icon: Upload, run: replace }, { label: "Delete", icon: Trash2, danger: true, run: remove }]} /></div>{document.description && <p className="mt-3 line-clamp-2 text-sm text-[#626f86]">{document.description}</p>}<div className="mt-4 flex items-center justify-between border-t border-[#f1f2f4] pt-3 text-xs text-[#626f86]"><span className="truncate">{document.updatedBy}</span><span>{formatDate(document.updatedAt)}</span></div></article> }

type MenuItem = { label: string; icon: typeof Pencil; danger?: boolean; run: () => void }
function Actions({ id, open, setOpen, items }: { id: string; open: boolean; setOpen: (id: string | null) => void; items: MenuItem[] }) { return <div className="relative" onClick={event => event.stopPropagation()}><button aria-label="More actions" onClick={() => setOpen(open ? null : id)} className="rounded p-2 text-[#626f86] hover:bg-[#dfe1e6]"><MoreHorizontal className="size-4" /></button>{open && <div className="absolute right-0 top-9 z-30 w-48 rounded-lg border border-[#dfe1e6] bg-white p-1 shadow-xl">{items.map(item => <button key={item.label} onClick={() => { setOpen(null); item.run() }} className={`flex w-full items-center gap-2 rounded px-3 py-2 text-left text-sm hover:bg-[#f1f2f4] ${item.danger ? "text-red-700" : "text-[#172b4d]"}`}><item.icon className="size-4" />{item.label}</button>)}</div>}</div> }

function FolderModal({ folder, parentId, isAdmin, onClose, onSaved }: { folder: DocumentFolder | null; parentId: number | null; isAdmin: boolean; onClose: () => void; onSaved: () => void }) { const [name, setName] = useState(folder?.name ?? ""); const [role, setRole] = useState(folder?.accessRole ?? "all"); const [saving, setSaving] = useState(false); const [error, setError] = useState(""); const save = async () => { setSaving(true); setError(""); try { const payload = { name, parentId: folder?.parentId ?? parentId, accessRole: role, systemKey: null }; if (folder) await axiosInstance.put(`/documents/folders/${folder.id}`, payload); else await axiosInstance.post("/documents/folders", payload); onSaved() } catch (e: unknown) { setError(message(e, "Could not save this folder.")) } finally { setSaving(false) } }; return <Modal title={folder ? "Edit folder" : "Create folder"} onClose={onClose}><div className="space-y-4 p-5"><Field label="Folder name" value={name} onChange={setName} autoFocus />{isAdmin && <label><span className="mb-1 block text-sm font-medium">Who can access this folder?</span><select value={role} onChange={event => setRole(event.target.value as DocumentFolder["accessRole"])} className="h-10 w-full rounded-lg border border-[#8590a2] bg-white px-3 text-sm"><option value="all">Everyone</option><option value="user">Users and administrators</option><option value="admin">Administrators only</option></select><span className="mt-1 block text-xs text-[#626f86]">Child folders inherit the restrictions of their parent.</span></label>}{error && <p className="rounded bg-red-50 p-3 text-sm text-red-700">{error}</p>}</div><ModalFooter onClose={onClose} onSave={() => void save()} saving={saving} disabled={!name.trim()} label={folder ? "Save changes" : "Create folder"} /></Modal> }

function DocumentModal({ document, onClose, onSaved }: { document: ManagedDocument; onClose: () => void; onSaved: () => void }) { const [name, setName] = useState(document.name); const [description, setDescription] = useState(document.description ?? ""); const [saving, setSaving] = useState(false); const [error, setError] = useState(""); const save = async () => { setSaving(true); setError(""); try { await axiosInstance.put(`/documents/${document.id}`, { name, description }); onSaved() } catch (e: unknown) { setError(message(e, "Could not save this document.")) } finally { setSaving(false) } }; return <Modal title="Document details" onClose={onClose}><div className="space-y-4 p-5"><Field label="File name" value={name} onChange={setName} autoFocus /><label><span className="mb-1 block text-sm font-medium">Description</span><textarea rows={4} value={description} onChange={event => setDescription(event.target.value)} placeholder="Add context for your team" className="w-full rounded-lg border border-[#8590a2] px-3 py-2 text-sm outline-none focus:border-[#0c66e4]" /></label>{error && <p className="rounded bg-red-50 p-3 text-sm text-red-700">{error}</p>}</div><ModalFooter onClose={onClose} onSave={() => void save()} saving={saving} disabled={!name.trim()} label="Save changes" /></Modal> }

function Modal({ title, onClose, children }: { title: string; onClose: () => void; children: React.ReactNode }) { return <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/45 p-4" onMouseDown={onClose}><div role="dialog" aria-modal="true" onMouseDown={event => event.stopPropagation()} className="w-full max-w-lg overflow-hidden rounded-xl bg-white shadow-2xl"><div className="flex items-center justify-between border-b border-[#dfe1e6] px-5 py-4"><h2 className="text-lg font-bold">{title}</h2><button onClick={onClose} className="rounded p-1.5 hover:bg-[#f1f2f4]"><X className="size-5" /></button></div>{children}</div></div> }
function ModalFooter({ onClose, onSave, saving, disabled, label }: { onClose: () => void; onSave: () => void; saving: boolean; disabled: boolean; label: string }) { return <div className="flex justify-end gap-2 border-t border-[#dfe1e6] px-5 py-4"><button onClick={onClose} className="rounded-lg px-4 py-2 text-sm font-semibold hover:bg-[#f1f2f4]">Cancel</button><button disabled={saving || disabled} onClick={onSave} className="inline-flex items-center gap-2 rounded-lg bg-[#0c66e4] px-4 py-2 text-sm font-semibold text-white disabled:opacity-50">{saving && <Loader2 className="size-4 animate-spin" />}{label}</button></div> }
function Field({ label, value, onChange, autoFocus }: { label: string; value: string; onChange: (value: string) => void; autoFocus?: boolean }) { return <label><span className="mb-1 block text-sm font-medium">{label}</span><input autoFocus={autoFocus} value={value} onChange={event => onChange(event.target.value)} className="h-10 w-full rounded-lg border border-[#8590a2] px-3 text-sm outline-none focus:border-[#0c66e4]" /></label> }

function SideButton({ active, icon: Icon, label, onClick }: { active: boolean; icon: typeof Folder; label: string; onClick: () => void }) { return <button onClick={onClick} className={`flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-sm font-semibold ${active ? "bg-[#8777d9] text-white" : "text-slate-200 hover:bg-white/10"}`}><Icon className="size-4" />{label}</button> }
function ViewButton({ active, icon: Icon, label, onClick }: { active: boolean; icon: typeof LayoutList; label: string; onClick: () => void }) { return <button title={label} onClick={onClick} className={`rounded-md p-2 ${active ? "bg-[#e9f2ff] text-[#0c66e4]" : "text-[#626f86] hover:bg-[#f1f2f4]"}`}><Icon className="size-4" /></button> }
function FolderIcon({ locked, large = false }: { locked: boolean; large?: boolean }) { const Icon = locked ? FolderLock : Folder; return <div className={`flex shrink-0 items-center justify-center rounded-lg bg-[#e9f2ff] text-[#0c66e4] ${large ? "size-12" : "size-10"}`}><Icon className={large ? "size-7" : "size-5"} /></div> }
function FileIcon({ document, large = false }: { document: ManagedDocument; large?: boolean }) { const Icon = iconFor(document); return <div className={`flex shrink-0 items-center justify-center rounded-lg ${toneFor(document)} ${large ? "size-12" : "size-10"}`}><Icon className={large ? "size-6" : "size-5"} /></div> }
function Empty({ searched, canUpload, onUpload }: { searched: boolean; canUpload: boolean; onUpload: () => void }) { return <div className="flex min-h-72 flex-col items-center justify-center rounded-xl border border-dashed border-[#b7bec8] bg-white p-8 text-center"><div className="mb-4 flex size-14 items-center justify-center rounded-2xl bg-[#e9f2ff] text-[#0c66e4]"><Files className="size-7" /></div><h2 className="font-semibold">{searched ? "No matching documents" : "This space is empty"}</h2><p className="mt-1 max-w-md text-sm text-[#626f86]">{searched ? "Try a different file or folder name." : canUpload ? "Upload the first document or create a folder to organize this space." : "Open a subsystem folder to add documents."}</p>{canUpload && !searched && <button onClick={onUpload} className="mt-4 inline-flex items-center gap-2 rounded-lg bg-[#0c66e4] px-4 py-2 text-sm font-semibold text-white"><Upload className="size-4" /> Upload a document</button>}</div> }

function documentActions(document: ManagedDocument, props: { download: (d: ManagedDocument) => void; star: (d: ManagedDocument) => void; editDocument: (d: ManagedDocument) => void; replaceDocument: (d: ManagedDocument) => void; removeDocument: (d: ManagedDocument) => void }): MenuItem[] { return [{ label: document.isStarred ? "Remove star" : "Add to starred", icon: Star, run: () => props.star(document) }, { label: "Download", icon: ArrowDownToLine, run: () => props.download(document) }, { label: "Rename & details", icon: Pencil, run: () => props.editDocument(document) }, { label: "Replace file", icon: Upload, run: () => props.replaceDocument(document) }, { label: "Delete", icon: Trash2, danger: true, run: () => props.removeDocument(document) }] }
function iconFor(document: ManagedDocument) { const type = document.contentType; const name = document.name.toLowerCase(); if (type.startsWith("image/")) return FileImage; if (type.includes("spreadsheet") || /\.(xlsx?|csv)$/.test(name)) return FileSpreadsheet; if (type.includes("zip") || /\.(zip|rar|7z)$/.test(name)) return FileArchive; if (type.includes("pdf") || type.startsWith("text/") || /\.(docx?|txt|md|pdf)$/.test(name)) return FileText; return File }
function toneFor(document: ManagedDocument) { const Icon = iconFor(document); if (Icon === FileImage) return "bg-violet-50 text-violet-700"; if (Icon === FileSpreadsheet) return "bg-emerald-50 text-emerald-700"; if (Icon === FileArchive) return "bg-amber-50 text-amber-700"; if (Icon === FileText) return "bg-blue-50 text-blue-700"; return "bg-slate-100 text-slate-700" }
function accessLabel(role: DocumentFolder["accessRole"]) { return role === "admin" ? "Administrators only" : role === "user" ? "Users & administrators" : "Everyone" }
function formatBytes(bytes: number) { if (bytes < 1024) return `${bytes} B`; if (bytes < 1024 ** 2) return `${(bytes / 1024).toFixed(1)} KB`; return `${(bytes / 1024 ** 2).toFixed(1)} MB` }
function formatDate(value: string) { return new Date(value).toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" }) }
function message(error: unknown, fallback: string) { if (typeof error === "object" && error && "response" in error) { const response = (error as { response?: { data?: { message?: string } } }).response; return response?.data?.message ?? fallback } return fallback }
