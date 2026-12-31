import { build } from 'esbuild'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import http from 'node:http'

async function bundle() {
  const result = await build({
    entryPoints: ['src/main.js'],
    bundle: true,
    format: 'iife',
    minify: true,
    write: false,
    legalComments: 'inline',
    loader: { '.jpg': 'dataurl', '.woff2': 'dataurl', '.css': 'text' },
  })
  const notices = await Promise.all(
    ['three', '@fontsource/barlow-condensed', '@fontsource/ibm-plex-mono'].map(
      async (name) => name + '\n' + (await readFile('node_modules/' + name + '/LICENSE', 'utf8')),
    ),
  )
  const html = (await readFile('src/index.html', 'utf8')).replace(
    '</body>',
    () =>
      '<!-- Third-party notices\nSky panorama CC0 by Greg Zaal, https://polyhaven.com/a/the_sky_is_on_fire\n' +
      notices.join('\n').replaceAll('--', '- -') +
      '\n-->\n</body>',
  )
  const single = html.replace(
    '<!--bundle-->',
    () => '<script>' + result.outputFiles[0].text.replaceAll('</script', '<\\/script') + '</script>',
  )
  await mkdir('dist', { recursive: true })
  await writeFile('dist/Timelapse.html', single)
  return single
}

await bundle()
if (process.argv.includes('--serve')) {
  const port = Number(process.env.PORT || 4173)
  http
    .createServer(async (req, res) => {
      if (req.url !== '/' && !req.url.startsWith('/?')) return res.writeHead(404).end()
      try {
        res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' })
        res.end(await bundle())
      } catch (error) {
        res.end(String(error))
      }
    })
    .listen(port, '127.0.0.1', () => console.log('http://127.0.0.1:' + port))
}
