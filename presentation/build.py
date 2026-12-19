"""Build a portable, offline presentation. No packages or network required."""
from pathlib import Path
from base64 import b64encode
import json, mimetypes
root = Path(__file__).resolve().parent
assets = root/'assets'
def embed(path):
    return 'data:'+mimetypes.guess_type(path.name)[0]+';base64,'+b64encode(path.read_bytes()).decode()
css = (root/'style.css').read_text()
media = {}
for path in assets.iterdir():
    if path.suffix in ['.ttf','.woff2'] or path.name=='cover.jpg':
        css = css.replace('assets/'+path.name,embed(path))
    elif path.suffix in ['.jpg','.webp','.mp3']:
        media[path.name] = embed(path)
html = (root/'index.html').read_text().replace('<link rel="stylesheet" href="style.css">','<style>'+css+'</style>')
html = html.replace('<div id="icons"></div>','<div id="icons">'+(root/'icons.svg').read_text()+'</div>')
html = html.replace('<script src="app.js"></script>', '<script>window.BUNDLED='+json.dumps(media)+';\n'+(root/'app.js').read_text()+'</script>')
licenses='\n'.join(p.read_text() for p in sorted(assets.glob('*.txt')))
html = html.replace('</body>', '<!--\n'+licenses.replace('--','—')+'\n-->\n</body>')
(root/'Baseer-ISEF.html').write_text(html)
