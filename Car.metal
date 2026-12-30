// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
// Material.extra.x 对应 Car.swift 分区。
struct CarTextures {
    texture2d<float> grit, board, legend, screen, scope;
};
struct CarState {
    float sand, weave, edge, weight;
    float3 lens, emission;
    float albedo;
};

namespace cart {
enum Zone {
    plain, shell, rim, alloy, drawer, flap, key, play, symbol, grip, pad, signal, navy, lip,
    wall, board, machined, rack, parts, core, flow, led, lamp, screen, scope, nose, pane, glow, bay, icon
};
constexpr sampler gritFilter(address::repeat, filter::linear, mip_filter::linear);
constexpr sampler atlas(address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(4));
constexpr sampler linearFilter(address::clamp_to_edge, filter::linear);
constant float3 white(0.871366983373, 0.921581983287, 1.);
float3 pilotColor(Material m) { return m.extra.y > 0. ? float3(1.,0.0512689989584,0.0144440001968) : float3(1.,0.132868012157,0.0202890005225); }
constant float3 luma(.24, .62, .14);
float sq(float x) { return x*x; }
float bell(float x) { return exp(-x*x); }
float edgeLight(float d, float w) {
    float a = max(fwidth(d)*.55,.0003);
    return 1.-smoothstep(w-a,w+a,abs(d));
}
float roundedBox(float2 d, float2 h, float r) {
    float2 b = abs(d)-h+r;
    return length(max(b,0.))+min(0.,max(b.x,b.y))-r;
}
float screw(float2 p, float size) {
    float2 q = p/size;
    float dist = length(q), a = max(fwidth(dist)*.62,.04);
    float head = 1.-smoothstep(.74-a,.74+a,dist);
    float socket = 1.-smoothstep(.31-a,.31+a,max(abs(q.y),dot(abs(q),float2(.866,.5))));
    return mix(1.-.46*bell((dist-.84)/.51)-.38*edgeLight(dist-.92,.13)+.31*edgeLight(dist-1.18,.075),
               mix(.86-.54*q.y+.47*edgeLight(dist-.66,.08),.035,socket),head);
}

// 尾罩灯珠随视角产生视差。
float3 frosted(texture2d<float> pcbMap, float2 pos, float3 localN, float3 N, float3 V, float d, float grain, float power) {
    float2 q = pos-.037*(V.xy-.32*normalize(localN).xy);
    float3 pcb = pcbMap.sample(atlas,.5+q*float2(2.73,-1.35)).rgb;
    float3 R = reflect(-V,N);
    float strip = bell((R.y-.47+.15*R.x)/.17)*smoothstep(-.5,.23,R.z);
    float light = .22*bell(d/.044)+.3*bell(d/.017)+.48*bell((d+.007)/.003);
    light *= .87+.24*sin(pos.y*26.)+power*.43;
    float3 lcd = mix(float3(.102,.115,.134)+.62*pcb*pcb,float3(.86,.909,1.),min(.96,light));
    float red = bell((q.x-.055)/.014)*(bell((q.y-.11)/.016)+bell((q.y-.154)/.016))
              + .85*bell((q.x+.076)/.018)*bell((q.y+.079)/.017);
    float led = bell((q.x-.052)/.036)*bell((q.y+.192)/.037);
    lcd += (.99+power)*float3(1.,.17,.026)*red+(.44+power)*led;
    lcd += .22*strip+.21*sq(1.-abs(dot(N,V)))+.039*grain;
    lcd += float3(.23,.26,.29)*bell((d+.023)/.0038)*(.54+.46*sin(pos.y*31.));
    return lcd*(1.-.23*bell((d+.032)/.009));
}
} // namespace cart

// 用零件坐标叠加金属细节和丝印，保留图集遮蔽。
void carBefore(thread CarState &s, CarTextures tex, Material m, float3 p, float3 localN, float3 N, float3 V, float2 uv,
               thread float3 &base, thread float &rough, thread float &metal, thread float3 &emission, float power) {
    using namespace cart;
    int z = int(m.extra.x);
    s = {};
    if (z == plain) return;
    if (z >= wall) {
        if (z == lamp || z == board) emission *= m.extra.z;
        if (z == core) {
            float3 tint = m.extra.y > 0. ? float3(1.,0.617206989322,0.187821002654) : float3(0.930110978428,0.938686029892,0.973444985691);
            emission = tint*(.67*m.extra.z*dot(emission,luma));
        }
        if (z == flow || z == led) emission *= .54*m.extra.z;
        if (z > parts) return;
        s.albedo = dot(base,luma)*1.31;
        base = float3(s.albedo);
        float pilot = z == wall ? smoothstep(.22,.63,emission.r-emission.g)*step(1.51,p.y) : 0.;
        emission = mix(white*dot(emission,luma)*(.7+.36*power),pilotColor(m)*(1.25+.72*power),pilot);
        s.emission = emission;
        return;
    }

    // 嵌片和接缝共用贴图。
    if (z == signal && p.x > -2. && p.x < -1.6 && p.y > 1.7)
        base *= mix(float3(0.665386989806,0.913099014666,0.),float3(0.838799011242,0.428689986607,0.0722720044083),m.extra.w)/m.base.rgb;
    float2 face = p.xy+float2(.43,.69)*p.z;
    float3 speck = tex.grit.sample(gritFilter,face*2.1).rgb-.5;
    float3 fleck = tex.grit.sample(gritFilter,face*.66).rgb-.5;
    s.sand = dot(speck,float3(.66,.34,.28))+fleck.y*.28;
    rough = m.properties.x+.105*s.sand;
    metal = m.properties.y;
    base *= 1.+.22*s.sand;
    if (z == shell) {
        // 红漆的绿通道近黑，改用红通道区分铝板和丝印。
        rough += .047*(1.-smoothstep(.15,.46,mix(base.g,base.r,m.extra.w)));
        float rear = step(uv.x,.4219)*step(uv.y,.625)*step(p.x,-1.399);
        float wing = smoothstep(.78,.81,p.z), tail = rear*step(.21,p.z);
        float bore = min(length(p.xy-float2(-1.74,.429)),length(p.xy-float2(1.668,.429)));
        float shadow = .34*bell((bore-.349)/.018)*wing+rear*(.69*bell((p.x+1.399)/.029)+.48*bell((p.y-.674)/.08));
        float2 pos = p.xy-float2(-2.072,1.316);
        float window = roundedBox(pos,float2(.142,.341),.054);
        shadow += tail*(.54*bell(window/.012)+.36*edgeLight(window,.004));
        float joint = min(abs(p.x+1.232),min(abs(p.x+.642),abs(p.x-1.206)));
        shadow += .36*wing*bell(joint/.008);
        float head = screw(float2(abs(p.x+.974)-.222,p.y-.356),.016);
        float fastener = screw(float2(abs(p.x+2.061)-.116,p.y-1.718),.0175);
        float cover = roundedBox(p.xy-float2(-1.653,1.378),float2(.219,.462),.029);
        float seam = tail*edgeLight(cover,.002)*(1.-smoothstep(1.716,1.815,p.y));
        float plinth = min(length(p.xy-float2(-1.134,.433)),length(p.xy-float2(-.814,.433)))-.061;
        plinth = min(plinth,length(p.xy-float2(-.974,.433))-.082);
        float stepDown = roundedBox(p.xy-float2(.257,.428),float2(.867,.124),.014);
        shadow += wing*(.65*bell(plinth/.012)+.47*bell(stepDown/.022));
        float arch = max(bell((bore-.377)/.008),bell((p.y-.44)/.035)*step(1.96,p.x));
        float seal = (.36*bell((bore-.417)/.042)+.179*bell((bore-.453)/.071))*(1.-smoothstep(.654,.746,abs(p.z)));
        shadow += seal*(1.-smoothstep(.67,.84,p.z));
        float u = 1.-smoothstep(1.71,1.813,p.y);
        base *= (1.-seam*.73)*(1.+.19*tail*edgeLight(cover-.004,.0014)*u);
        base *= max(.085,1.-shadow)*mix(1.,head,wing)*mix(1.,fastener,tail);
        base *= 1.+.21*tail*edgeLight(window-.011,.0025);
        float wear = max(tail*bell((window-.01)/.012),wing*max(bell((bore-.36)/.009),bell(joint/.009)));
        wear = max(wear,.93*wing*max(arch,max(bell(stepDown/.018),1.-smoothstep(.56,.83,head))));
        wear = max(wear,tail*bell(cover/.013)*(1.-smoothstep(1.73,1.8,p.y)));
        float grains = 1.1*fleck.x+tex.grit.sample(gritFilter,face*.174).r*.68;
        float chips = wear*smoothstep(.696,.95,grains)*(.74+.26*bell((bore-.36)/.019));
        base *= 1.-.94*chips;
        rough += .17*chips;
        metal *= smoothstep(.025,.26,mix(base.g,base.r,m.extra.w));

        // 光照后加倒角反差。
        s.edge = 1.+tail*u*.33*edgeLight(cover-.0031,.0018);
        s.edge *= (1.-.113*wing*bell((joint-.006)/.005))*(1.-.3*wing*bell((bore-.353)/.012));
        s.edge *= (1.-.18*tail*bell((p.x+1.407)/.02))*(1.-.41*tail*bell(window/.012));
        s.edge *= (1.-.4*seam)*(1.-.32*chips)*(1.-.33*seal);
        float aa = max(.0005,.62*fwidth(window));
        s.weight = tail*(1.-smoothstep(-aa,aa,window));
        if (s.weight > 0.) s.lens = frosted(tex.board,pos,localN,N,V,window,s.sand,power);
    } else if (z == flap) {
        float2 q = float2(p.x,p.y+.085);
        float4 ink = tex.legend.sample(atlas,.5+q/float2(1.692,-.167));
        float edge = roundedBox(q,float2(.839,.078),.009);
        float2 offset = float2(abs(p.x)-.803,q.y);
        base *= screw(offset,.018)*(1.-.54*edgeLight(edge+.004,.0027))*(.54+.46*smoothstep(0.,.026,-edge));
        float wear = max(bell((edge+.013)/.011),bell((length(offset)-.023)/.012));
        float grains = fleck.y+tex.grit.sample(gritFilter,face*.19).r*.65;
        base *= 1.-.71*wear*smoothstep(.672,.93,grains);
        base = mix(base,ink.rgb*ink.rgb,ink.a);
    } else if (z == pad) {
        float2 q = float2(p.x+.29*p.z,1.15*p.y-p.z)*float2(68.,79.);
        float2 warp = float2(dot(q,float2(.72,-.69)),dot(q,float2(.69,.72)));
        s.weave = (1.-smoothstep(.18,.66,max(fwidth(warp.x),fwidth(warp.y))))*sin(warp.x*6.2832)*sin(warp.y*6.2832);
        base *= 1.+.89*s.weave;
        rough += .04*s.weave;
    } else if (z == grip || z == play || z == key) {
        float2 dir = z == grip ? p.xy-float2(-2.62,1.42) : p.xy;
        float2 t = float2(atan2(dir.y,dir.x)*.057,p.z)*530.;
        float knurl = smoothstep(.019,.05,length(dir))*(1.-smoothstep(1.6,3.8,max(fwidth(t.x),fwidth(t.y))))*cos(t.x+t.y)*cos(t.x-t.y);
        base *= 1.+.37*knurl;
        rough -= .14*knurl;
    } else if (z == rim) {
        float r = length(p.xy), depth = abs(p.z), cut = 1130.*(r+.31*depth);
        float line = cos(cut)*(1.-smoothstep(1.,3.,fwidth(cut)));
        rough += .065*line;
        float groove = edgeLight(depth-.139,.003)+.61*edgeLight(depth-.154,.002);
        base *= (1.-.63*groove+.4*edgeLight(depth-.143,.002))*(.78+.22*smoothstep(.277,.321,r));
        base *= (.76+.24*smoothstep(.29,.331,r))*(1.+.15*line);
    }
}

float3 carAfter(CarState s, CarTextures tex, Material m, float3 p, float3 N, float3 V, float3 lit, float power) {
    using namespace cart;
    int z = int(m.extra.x);
    if (z >= wall && z <= parts) {
        float light = 0.;
        if (z == board || z == wall) {
            float2 gap = float2(1.324,.465)-abs(p.xy-float2(.094,1.222));
            float edge = exp(-21.*min(abs(gap.x),abs(gap.y)));
            float seam = exp(-32.*abs(length(p.xy-float2(.054,1.12))-.37));
            float behind = 1.-smoothstep(-.19,.145,p.z);
            light = (edge*2.25+seam*1.12+.022)*behind*behind;
            light *= mix(.63+.37*smoothstep(.008,.102,s.albedo),1.,smoothstep(.82,1.55,p.y));
            light += (.064*edge+.02*seam)*(1.-behind);
        } else if (z == rack) {
            light = .54*smoothstep(.718,.762,p.y)*(1.-smoothstep(.47,.55,p.z));
        }
        if (z == wall || z == machined) light += .065*sq(1.-saturate(abs(dot(N,V))))*smoothstep(.014,.16,s.albedo);
        float3 metal = lit-s.emission;
        return mix(metal,float3(dot(metal,luma)),.82)+s.emission+white*light*(.44+.6*power);
    }
    if (z >= shell && z <= flap) {
        float neutral = dot(lit,float3(.243,.672,.085)), hot = max(0.,neutral-.40);
        lit = mix(lit,float3(neutral),mix(.72,.04,m.extra.w))*(1.+.17*hot)/(1.+.61*hot)*(1.+.095*s.sand);
        if (z == shell) lit = mix(lit*s.edge,s.lens,s.weight);
    } else if (z == pad) lit = lit*(1.+.17*s.weave)+.038*sq(1.-abs(dot(N,V)));
    return lit;
}

namespace cart {
float3 encode(float3 c) {
    return select(1.055*pow(max(c,0.),float3(1./2.4))-.055,c*12.92,c<=.0031308);
}

// 缩小弯屏时融合灯珠。
float3 panelLED(texture2d<float> map, float2 uv) {
    float2 res(150.,23.);
    float2 q = (uv-.5)*float2(3.08/.0197,.584/.023)+res*.5;
    float bend = smoothstep(12.,68.,q.x)*(1.-smoothstep(66.,108.,q.x));
    q += (q.y-11.5)*bend*float2(.79,.62);
    float2 at = q/res, cell = fract(q)-.5;
    float w = max(length(dfdx(q)),length(dfdy(q))), d = length(cell);
    float aa = clamp(w*.49,.018,.23);
    float hole = 1.-smoothstep(.415-aa,.415+aa,d);
    float lens = 1.-smoothstep(.307-aa,.307+aa,d);
    float bevel = exp(-180.*sq(d-.375));
    float2 glint = cell+float2(.12,.18);
    float3 dark(.017,.018,.019);
    float3 off = dark*(1.-.84*hole)+.055*exp(-80.*dot(glint,glint))+.018*lens+.09*bevel*max(0.,cell.y+.08);
    float3 bloom = map.sample(atlas,at,level(max(1.12,log2(max(.01,w))))).rgb;
    // 能分出灯珠时直接取珠心，避免取整后的梯度在格线两边跳级。
    float3 lamp = map.sample(atlas,(floor(q)+.5)/res,level(0.)).rgb;
    float3 lit = max(0.,lamp-.009)*(lens*1.72+.39*exp(-12.*d*d));
    float3 leds = mix(off+lit+.14*bloom,dark+map.sample(atlas,at).rgb*1.46+.092*bloom,smoothstep(.34,.84,w));
    float2 edge = min(q,res-q);
    return mix(dark,leds,smoothstep(-.5,.4,min(edge.x,edge.y)));
}
float halo(float x, float w) { return exp2(-sq(x/w)); }
float line(float x, float w) {
    float d = max(.0006,.6*fwidth(x));
    return (1.-smoothstep(w-d,w+d,abs(x)))*min(1.,1.7*w/d);
}
// 沿穹顶母线找出显示窗边界，屏上只留薄反光。
float panel(float3 p) {
    float r = 1.138*sqrt(max(.001,1.-sq(max(0.,(p.y-.676)/1.299))));
    float z = .654*sqrt(max(.001,1.-sq(max(0.,(p.y-1.2586)/.7164))));
    float u = p.x < 1.855 ? p.x : 1.855+1.138*atan2((p.x-1.855)/max(.01,r-.056),p.z/max(.01,z-.056));
    float t = smoothstep(2.113,3.52,u), h = .71516+.92432*t;
    float2 q = abs(float2(u-3.225,(p.y-1.5428+.22476*t)/h))-float2(1.448,.209);
    return (length(max(q,0.))+min(0.,max(q.x,q.y))-.106)*mix(h,1.,smoothstep(-.14,.14,q.x-q.y));
}
float diode(float2 xy, float2 at, float radius, float px) {
    float2 delta = xy-float2(.215+.945*at.x,at.y);
    float k = dot(delta,delta)/(radius*radius+.2/(px*px));
    return .8*exp2(-k)+.27*exp2(-.14*k)+.085*exp2(-.04*k);
}
// 散射只读已经画好的背景，保留预乘 alpha。Metal 纹理从左上角开始。
float4 diffusePane(texture2d<float> behind, float2 uv, float2 stepUV, float2 frag, float px) {
    float4 c = behind.sample(linearFilter,uv)*2.;
    float turn = fract(52.982*fract(dot(frag,float2(.06711,.00584))))*3.14159*smoothstep(180.,340.,px);
    float2 v = .327*float2(cos(turn),sin(turn));
    for (int i=0;i<6;++i) {
        float2 d = v*stepUV;
        c += behind.sample(linearFilter,uv+d)+behind.sample(linearFilter,uv-d);
        v = float2x2(-.864,.791,-.791,-.864)*v;
    }
    return c/14.;
}

float4 glass(bool dome, float3 p, float3 N, float3 V, float3 ray, float2 frag, float px, float power, texture2d<float> behind) {
    float facing = dot(N,V), incidence = min(abs(facing),1.), rim = pow(1.-incidence,3.);
    float3 R = reflect(-V,N), white(.94,.965,1.);
    float energy = .86+.3*power;
    float top = R.z+.07*R.y+.07*R.x+.018*p.x;
    float key = smoothstep(.35,.86,R.y)*(1.-smoothstep(.43,.97,abs(R.x+.12)));
    float lamp = key*(.16*halo(top,.29)+.23*(1.-smoothstep(.08,.16,abs(top)))+.2*line(top-.183,.013)+.09*halo(top+.21,.036));
    float side = halo(R.x-.78,.13)*smoothstep(-.15,.58,R.z);
    float2 size(behind.get_width(),behind.get_height());
    float2 uv = frag/size, stepUV = float2(1.,-1.)/size;
    float2 bend = V.xy*incidence-N.xy*sign(facing);
    float alpha, through;
    float3 color, under, radiance(0.);
    if (dome) {
        float3 forward = normalize(ray);
        float d = panel(p-forward*(.056/max(.41,facing)));
        float frost = smoothstep(-.048,.026,d);
        float base = p.y-.676, edge = min(base,p.x-1.591);
        float strip = .74*halo(edge-.014,.016)+.48*halo(edge-.017,.089);
        float window = .54*halo(d-.03,.037)+.17*halo(d-.046,.093);
        float floorLamp = (.47*halo(p.x-2.43,.219)+.28*halo(p.x-2.87,.096))*halo(base-.065,.078);
        float light = 1.-exp(-1.45*(energy*(strip+window+floorLamp+.18*rim)+.54*lamp+.31*side));
        color = mix(float3(.665,.68,.714),white,light);
        alpha = mix(.067+.15*lamp,.38+.49*light,frost)+.12*rim+.19*line(edge-.011,.0038);
        float front = smoothstep(-.06,.2,facing), lens = frost*front;
        alpha *= .09+.91*front;
        float2 slope = forward.xy/max(.24,forward.z);
        float2 board = p.xy-(p.z-.427)*slope;
        float2 pcb = abs(board-float2(1.94,1.004));
        float nearBoard = (1.-smoothstep(.28,.51,pcb.x))*(1.-smoothstep(.13,.255,pcb.y));
        alpha -= .027*nearBoard*lens*(1.-light);
        float4 sampleGlass = diffusePane(behind,uv+bend*px*.014*stepUV,stepUV*min(16.,px*(.023-.0055*nearBoard)),
                                        float2(frag.x,size.y-frag.y),px);
        float lamps = diode(board,float2(1.591,.954),.012,px)+diode(board,float2(1.591,.992),.014,px)
                    + diode(board,float2(1.591,1.03),.012,px)+diode(board-.023*slope,float2(1.798,.992),.016,px)
                    + diode(board-.045*slope,float2(1.493,.985),.012,px);
        lamps *= lens*smoothstep(.19,.38,p.z)*energy;
        radiance = .9*(float3(.76,.163,.032)*lamps+float3(.19,.51,.42)*sq(max(0.,lamps-.57)));
        radiance += white*lens*(.067*light*light+.056*halo(edge-.013,.009));
        float arch = smoothstep(.323,.361,length(p.xy-float2(1.668,.429)));
        color = mix(float3(.14,.15,.17),color,arch);
        alpha = mix(.31,alpha,arch);
        radiance *= arch;
        through = lens*arch*.96;
        under = sampleGlass.rgb+(1.-sampleGlass.a)*mix(float3(.59,.61,.65),white,light);
    } else {
        float sideDist = min(p.x+1.328,1.584-p.x);
        float base = p.y-max(.676,.434+sqrt(max(0.,sq(.447)-sq(p.x-1.668))));
        float edge = min(sideDist,p.z > 0. ? base : p.y-1.2586);
        float cut = line(edge-.005,.0045)+.74*line(edge-.031,.0038);
        float bevel = halo(edge-.016,.014), inner = halo(edge-.045,.012);
        float flare = .43+.28*R.y+.17*R.x+.12*cos(12.*p.y+3.*p.x);
        float shine = lamp*.81+.22*side+.39*rim;
        shine += .09*halo(top+.17,.048)*key+.075*halo(R.y-.31,.049)*smoothstep(.36,.71,R.z);
        cut *= .63+.54*flare;
        inner *= .59+.42*flare;
        float polish = min(1.,shine+.78*cut+.31*inner+.13*halo(base-.06,.054)*energy);
        color = mix(float3(.26,.31,.353),white,smoothstep(0.,.26,polish));
        alpha = .077+.54*bevel+polish;
        float2 shift = bend*(.013+.027*rim)+float2(.031*bevel*sign(.128-p.x),.011*inner);
        float4 sampleGlass = behind.sample(linearFilter,uv+shift*px*stepUV);
        float cover = behind.sample(linearFilter,uv).a;
        through = min(1.,.22+.66*bevel+.44*rim)*smoothstep(.5,.98,min(cover,sampleGlass.a));
        under = sampleGlass.rgb/max(.01,sampleGlass.a);
    }
    alpha = min(.965,alpha);
    float a = alpha+(1.-alpha)*through;
    return float4(mix(under,color,alpha/a)+radiance,a);
}
} // namespace cart

// 这些面直接用显示色合成，跳过棚灯和色调映射。
bool carSpecial(CarTextures tex, Material m, float3 p, float3 N, float3 V, float3 ray, float2 uv,
                float2 fragPx, float px, float power, texture2d<float> behind, thread float4 &result) {
    using namespace cart;
    int z = int(m.extra.x);
    if (z == nose || z == pane) result = glass(z == nose,p,N,V,ray,fragPx,px,power,behind);
    else if (z == screen) result = float4(encode(panelLED(tex.screen,uv)),1.);
    else if (z == scope) result = float4(encode(tex.scope.sample(atlas,uv).rgb),1.);
    else if (z == glow) {
        float2 v = uv*2.-1.;
        float r = dot(v,v), gain = m.extra.w;
        if (gain == -1.) {
            float haze = .79*exp(-r*29.)+.41*exp(-r*4.6);
            float3 halo = m.extra.y > 0. ? float3(255.,84.,17.) : float3(255.,101.,46.);
            result = float4(halo/255.,m.extra.z*haze);
        } else if (gain < 0.) {
            float haze = .61*exp(-r*4.8)+.39*exp(-r*29.);
            result = float4(encode(pilotColor(m)),-gain*haze*(.83+.4*power));
        } else {
            float dy = abs(v.y);
            float a = (1.-smoothstep(.79,1.,abs(v.x)))*(1.-smoothstep(.71,1.,dy));
            a *= smoothstep(.683,.739,p.y)*(1.-smoothstep(1.786,1.838,p.y));
            a *= .28*exp(-dy*19.)+.72*exp(-dy*4.);
            result = float4(encode(white),a*gain*(.69+.51*power));
        }
    } else return false;
    return true;
}
