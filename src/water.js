import * as T from 'three'
import { mesh, v } from './geometry.js'
import { Spray, random, breaker } from './simulation.js'

const skyCode = `
uniform sampler2D panorama;
uniform vec3 sun;
vec3 sky(vec3 d) {
  float h = max(d.y,0.);
  vec2 uv = vec2(0.55 + atan(d.x,-d.z)/6.283185, .508 + asin(min(.999,h))*.354);
  vec3 s = texture2D(panorama,uv).rgb;
  float l = dot(s,vec3(.31,.58,.11));
  vec3 storm = mix(vec3(.006,.037,.059), vec3(.62,.82,.88), pow(l,1.5));
  float hot = smoothstep(.025,.6,s.r-s.b);
  vec3 c = mix(storm,s*vec3(1.36,.96,.64),hot);
  c *= mix(vec3(1.),vec3(.38,.56,.68),smoothstep(.12,.62,h));
  float r = length(d-sun);
  c += vec3(1.,.58,.24)*(.034/(.036+r*r*6.) + .8*exp(-18.*r));
  c += vec3(2.,1.7,1.3)*(1.-smoothstep(.021,.023,r));
  return mix(c,vec3(.63,.74,.77),.32*exp(-26.*h));
}`

const output = `
  #include <tonemapping_fragment>
  #include <colorspace_fragment>
`
const oceanVS = `
attribute float age;
varying vec3 wp, wn;
varying float clock, top;
uniform float wall;
void main(){
  clock=age;
  vec3 p = position;
  top=uv.y;
  if(wall>0.5){
    p.z += 1.6*sin(age*.9)*top;
    p.y += .72*(cos(age*1.4)-1.)*top;
    p.x += .24*sin(2.*age)*top;
  }else{
    p.y += .155*sin(1.83*p.z+.51*p.x-age*2.)+.094*sin(p.x*1.17-p.z*1.63-age*1.37)+.036*sin(p.x*4.51+p.z*3.2+age);
  }
  wn = normal;
  wp = p;
  gl_Position=projectionMatrix*viewMatrix*vec4(p,1.);
}`
const oceanFS =
  skyCode +
  `
uniform sampler2D noiseMap, mirror;
uniform mat4 reflectedVP;
uniform vec3 origin, aim;
uniform float lit, edge, wall;
varying vec3 wp, wn;
varying float clock, top;
vec3 noise(vec2 p) {
  return texture2D(noiseMap,p/256.).rgb;
}
vec3 surf(vec2 p) {
  mat2 m=mat2(.88,-.47,.47,.88);
  vec3 a=noise(p);
  a+=noise(p*m*2.3+vec2(1.,clock*.72))*.59;
  a+=noise(p*5.81-clock*.5)*.32;
  a+=noise(p*m*13.4)*.19;
  a+=noise(p*28.2)*.125;
  return a-.5*2.225;
}
void main(){
  vec3 look=normalize(wp-cameraPosition);
  float dist=length(wp-cameraPosition);
  vec2 coord=wall>.5 ? vec2(wp.x*3.1,wp.y*1.65+wp.z*.65) : wp.xz*vec2(1.4,2.6);
  vec3 n=surf(coord+vec2(clock*.3,-clock*.97));
  vec3 b=surf(coord*.34+n.xy*.34);
  vec3 N = normalize(cross(dFdx(wp),dFdy(wp)));
  if(wall>.5) N=normalize(faceforward(wn,look,wn)+vec3(n.x,n.y,n.z)*.36+b*.31);
  else N=normalize(N+vec3(n.r,.0,n.g)*.42+b*.18);
  vec3 refl=reflect(look,N);
  float fres=.052+.87*pow(1.-clamp(dot(-look,N),.0,1.),3.6);
  vec3 base=mix(vec3(.003,.036,.057),vec3(.014,.175,.176),.4+b.r*.53+wp.y*.056);
  if(wall>.5) base+=vec3(.014,.27,.27)*pow(top,2.)*(.9+b.g);
  vec3 reflected = sky(vec3(refl.x,abs(refl.y),refl.z));
  if (wall<.5) {
    vec4 image=reflectedVP*vec4(wp.x,0.,wp.z,1.);
    vec2 at=image.xy/image.w*.5+.5+N.xz*vec2(.053,.106);
    if (min(at.x,at.y)>.0 && max(at.x,at.y)<1.) {
      vec4 reflection=texture2D(mirror,at);
      reflected=mix(reflected,reflection.rgb,reflection.a*.95);
    }
  }
  float glint = pow(max(0.,dot(refl,sun)),260.);
  vec3 color = mix(base, reflected, fres*.86) + vec3(2.4,1.16,.48)*glint;
  float f = n.b*.44+b.g*.57;
  float foam=wall>.5 ? smoothstep(.73,1.13,top+f*.55)+.68*smoothstep(.36,.68,f) :
    smoothstep(.37,.63,f+wp.y*.24+.24*exp(-.022*dot(wp.xz-vec2(-1.,-10.),wp.xz-vec2(-1.,-10.))));
  color=mix(color,vec3(.76,.87,.87)*(.77+n.x*.36),clamp(foam,0.,1.));
  float spot=smoothstep(edge,mix(edge,1.,.7),dot(normalize(wp-origin),aim))*lit;
  color+=spot*vec3(.34,.43,.4)*(.6+f)*clamp(1.-dist/62.,0.,1.);
  color=mix(color,vec3(.47,.59,.64),1.-exp(-.005*dist));
  gl_FragColor=vec4(color,1.);
` +
  output +
  '}'

function waterGrid(scene, common, wall) {
  const g = wall ? new T.PlaneGeometry(1, 1, 170, 54) : new T.PlaneGeometry(164, 164, 212, 212)
  const { position: pos, uv } = g.attributes
  if (wall) {
    for (let i = 0; i < pos.count; i++) {
      const x = uv.getX(i) * 25 - 20,
        t = uv.getY(i)
      pos.setXYZ(i, ...breaker(x, t))
    }
    g.computeVertexNormals()
  } else {
    g.rotateX(-Math.PI / 2)
    for (let i = 0; i < pos.count; i++) {
      const spread = (t) => t * (0.29 + (0.71 * Math.abs(t)) / 82)
      pos.setXYZ(i, spread(pos.getX(i)), 0, spread(pos.getZ(i)) - 5)
    }
  }
  const ages = new T.BufferAttribute(new Float32Array(pos.count), 1).setUsage(T.DynamicDrawUsage)
  g.setAttribute('age', ages)
  const obj = mesh(
    scene,
    g,
    new T.ShaderMaterial({
      uniforms: { ...common, wall: { value: wall ? 1 : 0 } },
      vertexShader: oceanVS,
      fragmentShader: oceanFS,
      side: T.DoubleSide,
    }),
  )
  obj.frustumCulled = false
  obj.userData.skipMirror = true
  return {
    reset() {
      ages.array.fill(0)
      ages.needsUpdate = true
    },
    step(dt, beam) {
      if (!beam.lit) return
      const xyz = pos.array,
        a = ages.array
      for (let i = 0, j = 0; i < a.length; i++, j += 3) {
        const x = xyz[j],
          y = xyz[j + 1],
          z = xyz[j + 2]
        if (wall) {
          const t = uv.getY(i)
          a[i] +=
            dt *
            beam.rate(
              x + 0.24 * Math.sin(2 * a[i]) * t,
              y + 0.72 * (Math.cos(a[i] * 1.4) - 1) * t,
              z + 1.6 * Math.sin(a[i] * 0.9) * t,
            )
        } else a[i] += dt * beam.rate(x, y, z)
      }
      ages.needsUpdate = true
    },
  }
}

const dropVS = `
  attribute float size;
  uniform float screen,lit,edge;
  uniform vec3 aim,origin,sun;
  varying float flash,alpha,shade;
  void main(){
    vec4 pt=viewMatrix*vec4(position,1.);
    gl_Position=projectionMatrix*pt;
    float d=max(1.,-pt.z);
    vec3 ray=normalize(position-origin);
    flash=lit*smoothstep(edge,1.,dot(ray,aim));
    float px=size*screen/d;
    gl_PointSize=clamp(px,1.,24.);
    alpha=smoothstep(.0,.25,position.y)*min(px,.92);
    shade=.5+.5*dot(ray,sun);
  }`
const dropFS =
  `
  varying float flash,alpha,shade;
  void main(){
    vec2 p=gl_PointCoord*2.-1.;
    float r=dot(p,p);
    if(r>1.) discard;
    float glint=pow(max(0.,1.-length(p-vec2(.25,-.42))),3.);
    vec3 c=mix(vec3(.29,.61,.73),vec3(1.,.83,.59),smoothstep(.91,1.,shade));
    c*=.76+1.12*r+glint*4.+flash*1.44;
    gl_FragColor=vec4(c,alpha*(.52+.31*r+.18*flash));
  ` +
  output +
  '}'

export function buildSea(scene, panorama) {
  const rand = random(9)
  const data = Uint8Array.from({ length: 256 * 256 * 4 }, () => rand() * 256)
  const noiseMap = new T.DataTexture(data, 256, 256)
  noiseMap.wrapS = noiseMap.wrapT = T.RepeatWrapping
  noiseMap.magFilter = T.LinearFilter
  noiseMap.minFilter = T.LinearMipmapLinearFilter
  noiseMap.generateMipmaps = true
  noiseMap.needsUpdate = true
  const target = new T.WebGLRenderTarget(512, 320)
  const reflected = new T.PerspectiveCamera()
  const uniforms = {
    mirror: { value: target.texture },
    reflectedVP: { value: new T.Matrix4() },
    panorama: { value: panorama },
    noiseMap: { value: noiseMap },
    sun: { value: v(0.51, 0.101, -0.854).normalize() },
    screen: { value: 900 },
    origin: { value: v() },
    aim: { value: v() },
    edge: { value: 0.97 },
    lit: { value: 0 },
  }
  const sky = mesh(
    scene,
    new T.SphereGeometry(169, 48, 28),
    new T.ShaderMaterial({
      uniforms,
      side: T.BackSide,
      depthWrite: false,
      vertexShader:
        'varying vec3 dir; void main(){dir=position; gl_Position=projectionMatrix*viewMatrix*vec4(position+cameraPosition,1.);}',
      fragmentShader:
        skyCode +
        ' varying vec3 dir;void main(){gl_FragColor=vec4(sky(normalize(dir)),1.);' +
        output +
        '}',
    }),
  )
  sky.frustumCulled = false
  sky.userData.skipMirror = true
  sky.renderOrder = -1
  const grids = [waterGrid(scene, uniforms, false), waterGrid(scene, uniforms, true)]
  const spray = new Spray(44000)
  const geo = new T.BufferGeometry()
  const loc = new T.BufferAttribute(spray.xyz, 3).setUsage(T.DynamicDrawUsage)
  geo.setAttribute('position', loc)
  const sizes = Float32Array.from({ length: spray.count }, (_, i) =>
    i < spray.count * 0.56 ? 0.009 + Math.pow(rand(), 3) * 0.061 : 0.018 + Math.pow(rand(), 2) * 0.104,
  )
  geo.setAttribute('size', new T.BufferAttribute(sizes, 1))
  const points = new T.Points(
    geo,
    new T.ShaderMaterial({
      uniforms,
      vertexShader: dropVS,
      fragmentShader: dropFS,
      transparent: true,
      depthWrite: false,
    }),
  )
  points.frustumCulled = false
  points.userData.skipMirror = true
  scene.add(points)
  return {
    step(dt, beam) {
      if (!beam.lit) return
      spray.step(dt, beam)
      loc.needsUpdate = true
      for (const grid of grids) grid.step(dt, beam)
    },
    // Render a small linear-color image from below the surface. Skip the dock
    // directly under the player, the view model and the water sampling this target.
    reflect(renderer, view) {
      reflected.position.copy(view.position)
      reflected.position.y *= -1
      reflected.rotation.set(-view.rotation.x, view.rotation.y, 0, 'YXZ')
      reflected.projectionMatrix.copy(view.projectionMatrix)
      reflected.updateMatrixWorld()
      uniforms.reflectedVP.value.multiplyMatrices(
        reflected.projectionMatrix,
        reflected.matrixWorldInverse,
      )
      const hide = scene.children.filter((o) => o.visible && (o === view || o.userData.skipMirror))
      for (const obj of hide) obj.visible = false
      renderer.setRenderTarget(target)
      renderer.setClearAlpha(0)
      renderer.shadowMap.autoUpdate = false
      renderer.render(scene, reflected)
      renderer.shadowMap.autoUpdate = true
      renderer.setClearAlpha(1)
      renderer.setRenderTarget(null)
      for (const obj of hide) obj.visible = true
    },
    draw(beam, screen) {
      uniforms.screen.value = screen
      uniforms.origin.value.set(beam.x, beam.y, beam.z)
      uniforms.aim.value.set(beam.dx, beam.dy, beam.dz)
      uniforms.lit.value = beam.lit ? 1 : 0
      uniforms.edge.value = beam.edge
    },
    reset() {
      spray.reset()
      loc.needsUpdate = true
      for (const g of grids) g.reset()
    },
  }
}
