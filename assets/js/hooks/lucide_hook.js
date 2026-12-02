import { createIcons, icons } from "lucide"

export const LucideIcons = {
  mounted() {
    createIcons({ attrs: { "stroke-width": 2 } })
  },
  updated() {
    createIcons({ attrs: { "stroke-width": 2 } })
  }
}
