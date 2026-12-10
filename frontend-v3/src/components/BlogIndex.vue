<template>
  <div class="blog-shell">
    <h1 class="blog-title">Blog</h1>
    <p class="blog-sub">Notes from building a self-hosted geospatial knowledge pipeline.</p>
    <router-link
      v-for="p in posts"
      :key="p.slug"
      class="post-entry"
      :to="`/blog/${p.slug}`">
      <div class="post-meta">
        <time :datetime="p.date">{{ p.date }}</time>
        <span v-if="p.category"> · {{ p.category }}</span>
      </div>
      <div class="post-title">{{ p.title }}</div>
      <p class="post-excerpt">{{ p.excerpt }}</p>
      <div class="post-footer">
        <span class="read">Read →</span> · {{ readTime(p.body) }} min read
      </div>
    </router-link>
  </div>
</template>

<script>
// BlogIndex — the chronological post list. Content comes from the
// posts module (markdown files, newest first); no backend involved.
import { posts, readTime } from '../blog/posts'

export default {
  name: 'BlogIndex',
  computed: {
    posts() {
      return posts
    },
  },
  methods: {
    readTime,
  },
  mounted() {
    document.title = 'Blog — WorldKG'
  },
}
</script>

<style src="../blog/blog.css" scoped></style>
