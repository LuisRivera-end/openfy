const SVG_NS = 'http://www.w3.org/2000/svg'

/** Builds the standalone Openfy brand mark SVG matching app/components/recap/RecapBrandMark.vue. */
export function createBrandMarkSvg(accent = '#c8b9f5'): SVGSVGElement {
  const svg = document.createElementNS(SVG_NS, 'svg')
  svg.setAttribute('viewBox', '0 0 512 512')
  svg.setAttribute('aria-hidden', 'true')

  const bg = document.createElementNS(SVG_NS, 'rect')
  bg.setAttribute('width', '512')
  bg.setAttribute('height', '512')
  bg.setAttribute('rx', '112')
  bg.setAttribute('fill', '#09090b')
  svg.appendChild(bg)

  const disc = document.createElementNS(SVG_NS, 'circle')
  disc.setAttribute('cx', '256')
  disc.setAttribute('cy', '256')
  disc.setAttribute('r', '155')
  disc.setAttribute('fill', accent)
  svg.appendChild(disc)

  const ring = document.createElementNS(SVG_NS, 'circle')
  ring.setAttribute('cx', '256')
  ring.setAttribute('cy', '256')
  ring.setAttribute('r', '91')
  ring.setAttribute('fill', 'none')
  ring.setAttribute('stroke', '#09090b')
  ring.setAttribute('stroke-width', '18')
  svg.appendChild(ring)

  const spindle = document.createElementNS(SVG_NS, 'circle')
  spindle.setAttribute('cx', '256')
  spindle.setAttribute('cy', '256')
  spindle.setAttribute('r', '29')
  spindle.setAttribute('fill', '#09090b')
  svg.appendChild(spindle)

  const needle = document.createElementNS(SVG_NS, 'path')
  needle.setAttribute('d', 'M304 161v111')
  needle.setAttribute('stroke', accent)
  needle.setAttribute('stroke-width', '33')
  needle.setAttribute('stroke-linecap', 'round')
  svg.appendChild(needle)

  return svg
}
