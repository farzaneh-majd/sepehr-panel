import type { Metadata } from "next"
import { DocumentManagementView } from "@/components/documents/document-management-view"

export const metadata: Metadata = { title: "Document Management" }
export default function DocumentsPage() { return <DocumentManagementView /> }
