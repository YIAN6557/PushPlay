// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
constexpr sampler filtered(address::repeat, filter::linear, mip_filter::linear, max_anisotropy(4));
constexpr sampler isotropic(address::repeat, filter::linear, mip_filter::linear);

// 有切线时让它随骨架转动。车和带壳从曲面与贴图梯度恢复切线。
float3 perturb(float3 p, float3 n, float4 tangent, float2 uv, float3 texel, float strength, float side) {
    float3 t,b;
    if (abs(tangent.w)>.5) {
        t = normalize(tangent.xyz);
        b = normalize(cross(n,t))*tangent.w;
        t *= side;
    } else {
        float3 u = cross(dfdy(p),n), v = cross(n,dfdx(p));
        t = u*dfdx(uv).x+v*dfdy(uv).x;
        b = u*dfdx(uv).y+v*dfdy(uv).y;
        float scale = -side*rsqrt(max(1e-20,max(dot(t,t),dot(b,b))));
        t *= scale; b *= scale;
    }
    float3 normal = texel*2.-1.;
    return normalize(n*normal.z+strength*(t*normal.x+b*normal.y));
}
fragment float4 surface(Varying v [[stage_in]], bool front [[front_facing]],
    constant Object &o [[buffer(2)]], constant Frame &f [[buffer(3)]],
    texture2d<float> albedo [[texture(0)]], texture2d<float> ormMap [[texture(1)]],
    texture2d<float> normalMap [[texture(2)]], texture2d<float> lightMap [[texture(3)]],
    texture2d<float> env [[texture(4)]], depth2d<float> shadow [[texture(5)]],
    texture2d<float> behind [[texture(6)]],
    texture2d<float> grit [[texture(8)]], texture2d<float> board [[texture(9)]],
    texture2d<float> legend [[texture(10)]], texture2d<float> screen [[texture(11)]],
    texture2d<float> scope [[texture(12)]]) {
    Material m = o.material;
    float3 p = v.p, eye = f.camera.xyz-v.world, V = normalize(eye), raw = normalize(v.n);
    int kind = int(o.finish.z);
    float2 uv = kind==CarBody || kind==Tape || kind==Paper ? v.plate : v.uv;
    if (kind==Confetti) {
        float4 c = albedo.sample(isotropic,uv);
        return float4(c.rgb,c.a*v.color.a);
    }
    if (kind==TapeShade) {
        float2 edge = max(abs(v.p.xy)*float2(1.94,1.38)-float2(.682,.408),0.);
        return float4(.033,.04,.055,exp(-dot(edge,edge)*79.)*m.base.a);
    }
    if (kind==Ground) {
        float r = length(uv*2.-1.);
        float opacity = r<.30 ? 1.-1.30*r : r<.63 ? .61-.41*(r-.3)/.33 : max(0.,.2*(1.-r)/.37);
        return float4(0.,0.,0.,opacity*m.base.a);
    }
    if (kind==Cornea) return float4(displayRGB(eyeLight(p,raw,V,f.eyes[int(o.finish.w)])),1.);
    if (kind==Lid) return float4(displayRGB(browLight(float3(uv.x*p.z,p.y,uv.y),raw,v.detail)),1.);
    if (kind==Fur) {
        float4 tuft = albedo.sample(filtered,uv);
        float coverage = smoothstep(.027,.88,tuft.a);
        if (coverage<.035) discard_fragment();
        float3 hair = v.color.rgb*(.65+.61*tuft.r);
#ifdef FIREWORK
        hair += festivalLight(v.world,raw,f)*(.068+.74*hair);
#endif
        return float4(displayRGB(hair),coverage);
    }
    float side = front ? 1. : -1.;
    float3 geom = raw*side;
    CarTextures tex{grit,board,legend,screen,scope};
    float power = f.lip.y;
    float3x3 basis = float3x3(o.model[0].xyz,o.model[1].xyz,o.model[2].xyz);
    if (kind==CarBody || kind==Pane || kind==Glow) {
        float4 col;
        float px = f.camera.w*length(basis[0])*f.camera.z/eye.z;
        if (carSpecial(tex,m,p,raw,V,eye*basis,uv,v.clip.xy,px,power,behind,col)) {
            return col;
        }
    }
    float4 sample;
    if (kind==Cloth) {
        float2 x = dfdx(uv), y = dfdy(uv);
        float k = min(1.,(6./3072.)*rsqrt(max(1e-15,max(dot(x,x),dot(y,y)))));
        sample = albedo.sample(filtered,uv,gradient2d(x*k,y*k));
    } else if (kind==Paper) {
        // 纸签在窄笔画处给更细一层留少量权重，转动时仍按投影连续选层。
        sample = albedo.sample(filtered,uv,bias(-.38));
    } else if (kind==Paw) {
        sample = albedo.sample(filtered,uv);
    } else sample = albedo.sample(isotropic,uv);
    if (kind==Paper) {
        if (sample.a<.42) discard_fragment();
    }
    float fur = 0.;
    float3 base = m.base.rgb*v.color.rgb;
    if (kind==Paw) {
        float3 grain = sample.rgb-.5;
        fur = smoothstep(.43,.57,v.color.g/max(.001,v.color.r));
        base *= .86+mix(grain.b*.076,dot(grain,float3(.58,.08,.087)),fur);
    } else base *= sample.rgb;
    float3 emission = m.emission.rgb*(kind==Paper ? sample.rgb : lightMap.sample(isotropic,uv).rgb);
    float4 orm = kind==Cloth ? ormMap.sample(filtered,uv) : ormMap.sample(isotropic,uv);
    float rough = m.properties.x*orm.g, metal = m.properties.y*orm.b;
    float ao = mix(1.,orm.r,m.properties.w);
    float3 N = geom;
    if (normalMap.get_width()>1) {
        float3 texel = kind==Cloth ? normalMap.sample(filtered,uv).rgb : normalMap.sample(isotropic,uv).rgb;
        N = perturb(v.world,geom,v.t,uv,texel,m.properties.z,side);
    }
    if (kind==Ornament) {
        float gilt = albedo.sample(filtered,uv).r * step(0.,uv.x);
        metal = mix(v.detail.x,.63,gilt);
        rough = .58-.43*metal;
        float fiber = sin(uv.y*740.)*max(0.,1.-fwidth(uv.y)*180.);
        base = mix(v.color.rgb,float3(1.,.69,.17),gilt) * (1.+fiber*.08);
        emission = base*mix(v.color.a,.53,gilt);
    }
    CarState state{};
    if (kind==CarBody) carBefore(state,tex,m,p,normalize(raw*basis),geom,V,uv,base,rough,metal,emission,power);
    float sunLight = (kind==Paper || m.base.a<1.) ? 1. : shadowAt(shadow,v.world,raw,f.stage);
    Light l = shade(env,N,geom,V,base,emission,rough,metal,kind==Cloth ? orm.a : (kind==CarBody && m.base.a<1. ? .4 : 1.),m.emission.w,o.finish.xy,ao,sunLight);
    float3 lit = l.lit;
    if (kind==CarBody) lit = carAfter(state,tex,m,p,N,V,lit,power);
    if (kind==Cloth) lit = clothLight(int(v.detail.y+.5),saturate(v.detail.x),p,geom,N,V,base,l.diffuse,l.spec,ao,f);
    if (kind==Paw) {
        float edge = 1.-saturate(dot(N,V)), soft = saturate(.47+.53*dot(N,float3(-.52,.76,.39)));
        lit = .91*l.diffuse+l.spec*mix(.62,.18,fur);
        lit += base*(.12+.29*soft+.17*(1.-fur))+sqrt(base)*(.058+.37*soft)*edge*edge*fur;
    }
#ifdef FIREWORK
    float edge = 1.-saturate(dot(N,V));
    lit += festivalLight(v.world,N,f)*(.045+.62*base+edge*edge*(.13+.25*metal));
#endif
    return float4(displayRGB(lit),m.base.a);
}

// 每八个屏幕像素合成一字节，剔除地影和磁带的软投影。
vertex float4 outlineVertex(uint i [[vertex_id]]) {
    return float4(i==1 ? 3. : -1.,i==2 ? 3. : -1.,0.,1.);
}
// 取四个像素的平均值，连同预乘的透明度一起缩小。
fragment float4 shrink(float4 p [[position]], texture2d<float> src [[texture(0)]]) {
    constexpr sampler box(coord::pixel,address::clamp_to_edge,filter::linear);
    return src.sample(box,p.xy*2.);
}
fragment uint outline(float4 p [[position]], texture2d<float> src [[texture(0)]]) {
    uint2 q = uint2(p.xy)*uint2(8,1);
    uint mask = 0;
    for (uint i=0; i<8 && q.x+i<src.get_width(); ++i) {
        float4 c = src.read(q+uint2(i,0));
        if (c.a>.21 && (c.a>.92 || max(c.r,max(c.g,c.b))>c.a*.066)) mask |= 1u<<i;
    }
    return mask;
}
