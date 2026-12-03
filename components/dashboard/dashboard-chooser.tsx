"use client"

import Link from "next/link"
import { Boxes, ChevronRight, Files, LogOut, Settings, SquareKanban } from "lucide-react"
import { deleteCookie } from "cookies-next"
import { useRouter } from "next/navigation"
import { useUser } from "@/context/UserContext"

const choices = [
  { title: "Kanban Boards", description: "Plan work and manage delivery", href: "/dashboard/boards", icon: SquareKanban, iconColor: "text-[#8f00ff]", iconBackground: "bg-[#f8f0ff]" },
  { title: "Inventory", description: "Track assets, stock, locations, and ownership", href: "/dashboard/inventory", icon: Boxes, iconColor: "text-[#00875a]", iconBackground: "bg-[#e9f8f2]" },
  { title: "Document Management", description: "Share files by subsystem and role", href: "/dashboard/documents", icon: Files, iconColor: "text-[#0c66e4]", iconBackground: "bg-[#eaf2ff]" },
]

export function DashboardChooser() {
  const { user } = useUser()
  const router = useRouter()
  const name = [user?.firstName ?? user?.first_name, user?.lastName ?? user?.last_name].filter(Boolean).join(" ") || user?.username || "User"
  const logout = () => { deleteCookie("access"); deleteCookie("refresh"); router.replace("/login") }

  return (
    <main className="min-h-svh bg-[#f4f5f7] text-[#172b4d]">
      <header className="border-b border-[#dfe1e6] bg-white"><div className="mx-auto flex max-w-5xl items-center justify-between px-5 py-4"><div><p className="text-lg font-bold">Sepehr Panel</p><p className="text-xs text-[#626f86]">Workspace selector</p></div><div className="flex items-center gap-3"><span className="hidden text-sm text-[#44546f] sm:block">Signed in as <strong>{name}</strong></span><Link href="/dashboard/settings" className="rounded-md p-2 text-[#44546f] hover:bg-[#f1f2f4]" title="Account settings"><Settings className="size-4" /></Link><button onClick={logout} className="rounded-md p-2 text-[#44546f] hover:bg-[#f1f2f4]" title="Log out"><LogOut className="size-4" /></button></div></div></header>
      <section className="mx-auto max-w-6xl px-5 py-12"><p className="text-sm font-semibold uppercase tracking-wide text-[#0c66e4]">Choose a dashboard</p><h1 className="mt-2 text-3xl font-bold">What would you like to manage?</h1><p className="mt-2 text-[#626f86]">Your activity is recorded against your signed-in account.</p>
        <div className="mt-8 grid gap-5 md:grid-cols-2">{choices.map(({ title, description, href, icon: Icon, iconColor, iconBackground }) => <Link key={title} href={href} className="group flex min-h-28 items-center rounded-[18px] border border-[#dfe3e8] bg-white px-6 py-5 transition duration-200 hover:-translate-y-0.5 hover:border-[#b6c2cf] hover:shadow-[0_8px_24px_rgba(9,30,66,0.10)]"><div className={`flex size-[60px] shrink-0 items-center justify-center rounded-2xl ${iconBackground} ${iconColor}`}><Icon className="size-7" strokeWidth={2} /></div><div className="ml-5 min-w-0 flex-1"><h2 className="truncate text-xl font-semibold text-[#101828]">{title}</h2><p className="mt-1 truncate text-base text-[#626f86]">{description}</p></div><ChevronRight className="ml-4 size-5 shrink-0 text-[#9aa4b2] transition group-hover:translate-x-1 group-hover:text-[#0c66e4]" /></Link>)}</div>
      </section>
    </main>
  )
}
