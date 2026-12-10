// posts.js — the blog content loader.
// Posts live in src/blog/posts/*.md with a small frontmatter block
// (title, date, category, excerpt). import.meta.glob picks up every
// file, so a new post appears in the index automatically, sorted
// newest first. One home per transform: frontmatter parsing and
// sorting live here, not in the components.

const raw = import.meta.glob('./posts/*.md', { query: '?raw', eager: true })

function parseFrontmatter(text) {
  const match = /^---\n([\s\S]*?)\n---\n?([\s\S]*)$/.exec(text)
  if (!match) return { meta: {}, body: text }
  const meta = {}
  for (const line of match[1].split('\n')) {
    const idx = line.indexOf(':')
    if (idx > 0) meta[line.slice(0, idx).trim()] = line.slice(idx + 1).trim()
  }
  return { meta, body: match[2] }
}

export const posts = Object.entries(raw)
  .map(([path, mod]) => {
    const slug = path.replace('./posts/', '').replace('.md', '')
    const { meta, body } = parseFrontmatter(mod.default || mod)
    return {
      slug,
      title: meta.title || slug,
      date: meta.date || '',
      category: meta.category || '',
      excerpt: meta.excerpt || '',
      body,
    }
  })
  .sort((a, b) => (a.date < b.date ? 1 : -1))

export function getPost(slug) {
  return posts.find((p) => p.slug === slug) || null
}

export function readTime(body) {
  const words = body.split(/\s+/).length
  return Math.max(1, Math.round(words / 200))
}
