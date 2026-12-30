// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
// 底绒。

float fleck(float2 p) {
  float3 a = fract(p.xyx*float3(0.103100000473,0.113700004492,0.0942999994033));
  a += dot(a,a.yzx+31.32);
  return fract((a.x+a.y)*a.z);
}
float napNoise(float2 p) {
  float2 k = floor(p),f = fract(p);
  f = f*f*(3.-2.*f);
  return mix(mix(fleck(k),fleck(k+float2(1.,0.)),f.x),
             mix(fleck(k+float2(0.,1.)),fleck(k+1.),f.x),f.y)-.5;
}
float3 maskFur(float2 q, float3 n) {
  // 短绒沿颧骨向下，缩小时先隐去细丝再隐去毛束。
  float2 flow = float2(q.x-.32*q.y, q.y+.35*q.x+.009*sin(18.*q.x-12.*q.y));
  float2 p = flow*float2(78.,267.);
  float footprint = length(fwidth(p));
  float tuft = napNoise(.37*p) * (1.-smoothstep(1.,3.5,footprint));
  float fibre = napNoise(p+tuft*1.36) * (1.-smoothstep(.48,1.55,footprint));
  float light = clamp(dot(n,float3(-.42,.73,.47))+.24,0.,1.);
  float cap = smoothstep(-.046,.23,q.y);
  return float3(.048,.040,.036)*(.97+.22*light-.14*cap+.31*tuft+.41*fibre);
}

float3 muzzle(float3 lit, float3 p, float4 lip, float4 grin){
  float3 c = lit;
  float a = abs(p.z);
  float width = .137 + .014*lip.w;
  float u = a / width;
  float aa = clamp(.62*fwidth(p.y)+.28*fwidth(p.z),0.000899999973717,.018);
  float side = smoothstep(-.024,.024,p.z);
  float smile = mix(grin.y, grin.x, side);
  float frown = mix(grin.w, grin.z, side);
  float arc = .026 + .015*smile - .048*frown;
  float h = 1.831 + arc*u*u + 0.00250000001579*p.z/.137;
  float gap = lip.x*pow(max(0.,1.-u*u),.93);
  float taper = sqrt(max(0.,1.-u*u));
  float top = h + taper*0.00319999995445 + .024*gap;
  float bottom = h - taper*0.00340000012693 - .058*gap;
  float inner = min(top-p.y,p.y-bottom);
  float edge = 1.-smoothstep(width-aa,width+aa,a);
  float line = smoothstep(-aa,aa,inner)*edge;
  float crease = exp(-pow(abs((a-width)/.013),2.)-pow(abs((p.y-h)/.008),2.));
  c *= 1.-.28*crease;
  float chin = exp(-pow(abs((p.y-bottom+.008)/.007),2.))*edge;
  float cavity = exp(-pow(abs((p.y-h)/.014),2.))*edge;
  c *= 1.-.16*cavity;
  c += float3(.083,.057,.039)*chin;
  float depth = clamp((top-p.y)/max(.003,top-bottom),0.,1.);
  float3 inside = float3(.049,.023,.021)*(.48+.54*depth);
  float tongue = (bottom+.023*gap-.19*p.z*p.z*7.) - p.y;
  inside = mix(inside,float3(.37,.096,.082)*(.56+.51*depth),smoothstep(-aa,aa,tongue)*gap);
  float tooth = length(float2((a-.064)*1.02,p.y-top+.001)) - .013*lip.x;
  inside = mix(inside,float3(.92,.81,.62)*(.25+.48*smoothstep(.0,.012,top-p.y)),
    (1.-smoothstep(-aa,aa,tooth))*smoothstep(.23,.48,lip.x));
  return mix(c,inside,line*smoothstep(.48,.63,p.x));
}
float spot(float2 uv, float2 scale, float softness){
        float r = length(uv * scale);
        float w = max(softness, fwidth(r) * .55);
        return 1. - smoothstep(1. - w, 1. + w, r);
      }
float3 eyeLight(float3 p, float3 n, float3 view, EyeData eye) {
    float3 N = normalize(n), V = normalize(view);
    float3 sight = eye.sight.xyz;
    float4 aperture = eye.aperture, fold = eye.fold;
    float3 side = normalize(cross(sight, float3(0.,1.,0.)));
    float2 uv = float2(dot(p, side), dot(p, cross(side,sight))) / float2(.096, .110);
    float r = length(uv), aa = max(.008,.63*fwidth(r));
    float angle = atan2(uv.y,uv.x);
    // 虹膜放射纹固定，缩小渐隐。
    float grain = .5 * sin(51.*angle + 2.2*sin(17.*angle) + 8.*r)
                + .3 * sin(113.*angle - 5.*r) + .2*sin(31.*angle+3.*r);
    grain *= 1. - smoothstep(.013,.063,aa);
    float amber = smoothstep(.55, .8, r) * (1.-smoothstep(.78,0.985000006016,r));
    float3 iris = float3(.015,.009,.007) + float3(.045,.022,.012) * amber
               * (1.+.36*grain) * clamp(.65-.67*uv.y,.12,1.3);
    iris = mix(iris, float3(.006,.003,.002), smoothstep(.86,.98,r));
    iris = mix(float3(.003,.002,0.00159999997468), iris, smoothstep(.64-aa,0.694999984931+aa,r+.008*grain));

    // 沿睑缘弧线投影。
    float u = clamp(p.z * fold.x / aperture.x, -1., 1.);
    float v = sqrt(max(0., 1.-u*u));
    float origin = fold.y*u + fold.z*v*v;
    float flatter = clamp((.128 - aperture.y)*4.,0.,.18);
    float upper = origin + v*(aperture.y * (1.+flatter*u*u) + fold.w*u) - p.y;
    float lower = p.y - origin + v*aperture.z;
    float opening = smoothstep(-.005,.026,upper) * smoothstep(-.007,.013,lower);
    float shade = (.37+.63*opening) * (.54+.46*smoothstep(.007,.133,upper));
    float light = .65+.35*max(0.,dot(N,normalize(float3(-.6,.34,.77))));
    float3 ivory = mix(float3(.46,.30,.23),float3(.82,.77,.64),smoothstep(-.003,.035,min(upper,lower)));
    float3 col = mix(iris,ivory*light,smoothstep(0.987999952678-aa,1.+aa,r)) * shade;

    // 角膜球面上的主灯和右侧窄反光板，上睑落下时挡住灯。
    float2 lens = (N-V).xy + .31 * V.xy;
    float2 key = lens - float2(-0.144999997807,.176);
    // 眼睛缩到几像素宽时，摊开主灯并降低峰值，避免亮点落在像素缝里。
    float a = smoothstep(.04,.15,fwidth(key.x));
    float window = spot(key,float2(15.,13.)/(1.+.78*a),.26+.40*a)*(1.-.14*a);
    float fill = spot(lens-float2(.228,.109),float2(38.,27.),.36);
    float sky = spot(lens-float2(-.05,.29),float2(2.25,5.9),.89);
    float rim = pow(1.-clamp(dot(N,V),0.,1.),3.);
    float wet = exp(-abs(lower-.004)*520.) * smoothstep(.01,.05,upper);
    float3 gloss = float3(1.,.97,.88)*(.93*window+.037*exp(-40.*dot(key,key)))
               + float3(.72,.86,1.)*(.24*fill+.031*sky+.16*rim+.039*wet);
    col += gloss * smoothstep(-.003,.031,upper) * aperture.w * (1.-.72*smoothstep(.94,1.14,r));
    return col;
}

float3 browLight(float3 tuft, float3 n, float2 brow) {
        float3 N = normalize(n);
        float3 base = maskFur(tuft.xy,N);
        float crease = 1.-smoothstep(.023,.183,tuft.z);
        float roll = exp(-178.*(tuft.z-.246)*(tuft.z-.246));
        base *= 1.-.82*crease + .27*roll;
        float2 uv = brow*float2(8.,14.);
        float strands = napNoise(uv+float2(0.,1.4*sin(3.4*brow.x+brow.y)));
        strands *= 1.-smoothstep(.84,2.9,length(fwidth(uv)));
        float a = brow.x, h = brow.y + .35*strands;
        float roots = smoothstep(.0,.94,1.-a*a-h*h)*(1.-smoothstep(.62,.88,tuft.z));
        float sheen = clamp(.86+.22*N.y+.64*strands,0.,1.5);
        float3 tips = float3(.121,.083,.055)*sheen;
    return base + tips*roots;
}

// 帽布与卫衣保留纤维的方向、遮蔽和边缘反光。
float3 clothLight(int finish, float nap, float3 p, float3 nonPerturbedNormal, float3 normal, float3 view,
                 float3 base, float3 totalDiffuse, float3 totalSpecular, float ambientOcclusion, constant Frame &f) {
    float rim = 1. - saturate(abs(dot(nonPerturbedNormal, view)));
    float3 outgoingLight = totalDiffuse + totalSpecular;
    if (finish >= 7 && finish <= 14) {

        float cap = smoothstep(1.74,2.39,p.y+.04*abs(p.z));
        float turn = saturate(.55 + dot(nonPerturbedNormal,float3(-.51,.59,.36)));
        float edge = rim*rim;
        if (finish == 7) {
          float3 warm = float3(1.,.90,.78) * (.31+.57*turn);
          outgoingLight = .62*totalDiffuse + .035*totalSpecular + .46*base*warm;
          float floorLight = .88 + .16*nonPerturbedNormal.y;
          outgoingLight *= (1.-.47*cap)*floorLight;
          float nose = length((p.zy-float2(0.,1.948))/float2(.092,.062));
          outgoingLight *= 1.-.39*exp(-nose*nose)*smoothstep(.64,.83,p.x);
          float lipShadow = exp(-dot(p.zy-float2(0.,1.774),p.zy-float2(0.,1.774))*137.);
          outgoingLight *= 1.-.095*lipShadow;
          outgoingLight += (.014+.16*edge)*base;
          // 底绒也沿脸颊毛流走，接住外层细丝之间露出的空隙。
          float2 pile = float2(abs(p.z)-.47*p.x,p.y-.19*p.x)*float2(53.,234.);
          float under = napNoise(pile)*(1.-smoothstep(.52,2.,length(fwidth(pile))));
          float cheek = smoothstep(.24,.58,abs(p.z));
          float3 fluff = float3(.55,.429,.321)*(.37+.38*turn+.17*edge)*(1.-.27*cap);
          outgoingLight = mix(outgoingLight,fluff,.58*cheek)*(1.+.33*under*cheek);
          if (p.x>.35 && p.y<1.93) outgoingLight=muzzle(outgoingLight,p,f.lip,f.grin);
        } else if (finish == 8) {
          float2 q = float2(abs(p.z)-.258,p.y-2.083);
          float guard = smoothstep(.936,1.025,nap+.038*napNoise(q*float2(109.,282.)));
          outgoingLight = maskFur(q,nonPerturbedNormal)+float3(.077,.056,.042)*guard;
        } else if (finish == 9) {
          float top = saturate(dot(normal,float3(-.28,.79,.54)));
          float wrap = saturate(dot(normal,float3(.64,.28,.72)));
          outgoingLight = .82*totalDiffuse + .68*totalSpecular + float3(.009,.006,.005);
          outgoingLight += float3(.31,.27,.24)*pow(top,21.)+float3(.08,.076,.07)*pow(wrap,51.);
          float2 pit = (float2(abs(p.z),p.y)-float2(.05,1.956))/float2(.013,.019);
          pit.x -= .23*pit.y;
          outgoingLight *= 1.-.91*(1.-smoothstep(.62,1.24,length(pit)))*smoothstep(.915,.94,p.x);
        } else if (finish <= 12) {
          // 耳背、耳边、耳窝共用一层沿半径倒伏的短毛。
          float h = p.y-(p.z>0. ? 2.606 : 2.57);
          float2 axis = float2(p.x+.056,abs(p.z)-.606);
          float radial = length(float2(h,dot(axis,float2(-.59,.807))));
          float depth = dot(axis,float2(.807,.59));
          float2 hair = float2(55.*(radial-depth),37.*atan2(h,dot(axis,float2(-.59,.807)))+17.*depth);
          float tuft = napNoise(hair+float2(0.,.76*sin(55.*depth+hair.y*.12)))
            *(1.-smoothstep(.51,1.91,length(fwidth(hair))));
          float fringe = smoothstep(-.082,.06,depth+.018*tuft);
          float3 earBase = mix(float3(.28,.184,.132),float3(.66,.53,.39),fringe);
          float3 outer = (earBase*(.25+.46*turn+.23*edge)+.21*totalDiffuse)
                       * (.50+.55*smoothstep(.116,.231,radial)+.52*h);
          float3 inner = .34*totalDiffuse + float3(.059,.043,.036)*(.34+.41*turn-1.22*h);
          float fold = smoothstep(.096,.164,radial+.019*tuft)*smoothstep(-.018,.052,depth);
          outgoingLight = mix(inner,outer,finish == 11 ? .21*fold : 1.)*(1.+.27*tuft);
        } else {
          float3 tailBase = finish == 13 ? float3(.45,.356,.274) : float3(.073,.068,.066);
          outgoingLight = tailBase*(.23+.48*turn+.22*edge)+.20*totalDiffuse;
        }
    } else if (finish == 1) {
        // 绒面只在掠射角泛亮，褶谷保留遮蔽。
        float grazing = rim * rim * nap;
        outgoingLight = totalDiffuse * (.59 + .41 * ambientOcclusion) + .38 * totalSpecular;
        outgoingLight += sqrt(base) * ((.225 + .18 * rim * rim) * grazing + .022);
        // 墨绿绒衣在深色车漆旁补一点漫反光，保留针圈的明暗。
        outgoingLight += sqrt(base) * .024 * smoothstep(.40, .54, nap);
    } else if (finish == 2) {
        float wrap = saturate(dot(nonPerturbedNormal,float3(-.76,.15,.63)));
        outgoingLight = mix(outgoingLight,base*float3(1.,.87,.81)*(.46+1.11*wrap),.26);
    } else if (finish == 4) {
      outgoingLight += float3(.013, .009, .008);
    } else if (finish == 5) {
      float wrap = saturate(dot(nonPerturbedNormal, float3(-.8, .49, .35)));
      outgoingLight = outgoingLight * .8 + float3(.026, .025, .025) + .052 * wrap;
    } else if (nap > 0.) {
      float3 gray = float3(dot(outgoingLight, float3(.23, .64, .13)));
      outgoingLight = mix(outgoingLight, gray, .83 * nap);
      outgoingLight += sqrt(max(base, float3(.009))) * nap * (.37 * rim * rim + .086);
    }
    return outgoingLight;
}
