<template>
  <div class="blog-shell">
    <router-link class="back" to="/blog">← Back to blog</router-link>
    <article v-if="post">
      <h1 class="post-title">{{ post.title }}</h1>
      <div class="post-meta">
        <time :datetime="post.date">{{ post.date }}</time>
        <span v-if="post.category"> · {{ post.category }}</span>
        · {{ readTime(post.body) }} min read
      </div>
      <div class="prose" v-html="rendered"></div>
    </article>
    <p v-else class="text-secondary">Post not found.</p>
  </div>
</template>

<script>
// BlogPost — renders one post from the posts module. The markdown is
// author-owned content, so no sanitizer is applied. Head tags are set
// per post (title + description) for link previews and crawlers.
import { getPost, readTime } from '../blog/posts'
import { marked } from 'marked'

export default {
  name: 'BlogPost',
  data() {
    return {
      post: null,
    }
  },
  computed: {
    rendered() {
      return this.post ? marked.parse(this.post.body) : ''
    },
  },
  watch: {
    '$route.params.slug': {
      immediate: true,
      handler(slug) {
        this.post = getPost(slug)
        if (this.post) {
          document.title = `${this.post.title} — WorldKG`
          this.setMeta('description', this.post.excerpt)
          this.setMeta('og:title', this.post.title)
          this.setMeta('og:description', this.post.excerpt)
          this.$nextTick(() => this.linkImages())
        }
      },
    },
  },
  methods: {
    readTime,
    // Screenshots with small text (terminal output) need the native
    // resolution to be readable. Wrap every rendered image in a link to
    // its full-size source so a click opens it unscaled.
    linkImages() {
      const container = this.$el && this.$el.querySelector('.prose')
      if (!container) return
      for (const img of container.querySelectorAll('img')) {
        if (img.parentElement.tagName === 'A') continue
        const a = document.createElement('a')
        a.href = img.src
        a.target = '_blank'
        a.rel = 'noopener'
        img.before(a)
        a.appendChild(img)
      }
    },
    setMeta(name, content) {
      let el = document.head.querySelector(`meta[name="${name}"]`)
      if (!el) {
        el = document.createElement('meta')
        el.name = name
        document.head.appendChild(el)
      }
      el.content = content
    },
  },
}
</script>

<style src="../blog/blog.css"></style>
