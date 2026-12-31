// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
// 预滤波棚光的六个面。低于 16 像素的粗糙层横向排列。
constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);
float3 tile(texture2d<float> env, float3 d, float mip) {
    float3 a = abs(d);
    float side = exp2(max(4.,mip));
    float2 q;
    float face, signFace;
    if (a.x>a.z && a.x>a.y) {
        q = float2(sign(d.x)*d.z,d.y)/a.x;
        face = 0; signFace = d.x;
    } else if (a.z>a.y) {
        q = float2(-sign(d.z)*d.x,d.y)/a.z;
        face = 2; signFace = d.z;
    } else {
        q = float2(-d.x,-sign(d.y)*d.z)/a.y;
        face = 1; signFace = d.y;
    }
    float2 uv = (q+1.)*(.5*side-1.)+1.;
    uv += float2(face*side+max(4.-mip,0.)*48.,1024.-4.*side+(signFace<0 ? side : 0.));
    return env.sample(linearClamp,uv/float2(768.,1024.)).rgb;
}
float3 radiance(texture2d<float> env, float3 N, float3 V, float r) {
    float3 ray = normalize(mix(reflect(-V,N), N, r*r));
    float l = r>=.8 ? 3.-5.*r : r>=.4 ? 5.-7.5*r : r>=.21 ? 2.+(.4-r)/.095 : min(8.,-2.*log2(1.16*r));
    float i = floor(l);
    return mix(tile(env,ray,i),tile(env,ray,min(8.,i+1.)),fract(l));
}
float2 brdfFit(float nv, float r) {
    float4 k = float4(1.,.0425,1.04,-.04)-r*float4(1.,.0275,.572,-.022);
    return k.zw + float2(-1.04,1.04)*(min(k.x*k.x,exp2(-9.28*nv))*k.x+k.y);
}
float fresnel(float t) { return exp2((-5.55473*t-6.98316)*t); }
float3 ggx(float3 L, float3 N, float3 V, float r, float3 f0, float f90) {
    float3 h = normalize(L+V);
    float nl = saturate(dot(N,L)), nv = saturate(dot(N,V)), nh = saturate(dot(N,h));
    float a = r*r*r*r;
    float d = nh*nh*(a-1.)+1.;
    float vis = nl*sqrt(a+(1.-a)*nv*nv)+nv*sqrt(a+(1.-a)*nl*nl);
    return mix(f0,float3(f90),fresnel(saturate(dot(V,h))))*(.5*M_1_PI_F*a/(d*d*max(vis,1e-6)));
}
float shadowAt(depth2d<float> depth, float3 p, float3 n, float4 stage) {
    constexpr sampler nearest(coord::normalized,address::clamp_to_edge,filter::nearest,compare_func::less_equal);
    float3 c = lampSpace(p,.011*n,stage);
    float2 uv = c.xy*float2(.5,-.5)+.5;
    float s = 0;
    // 三行大间距和两行交错点，中心再补两个样本。
    for (int j=-2;j<=2;j++) {
        int b = (j&1) ? 1 : 2;
        for (int i=-b;i<=b;i+=(j==0 ? 1 : b)) {
            s += depth.sample_compare(nearest,uv+float2(i,j)*(1.2/stage.yz),c.z-.00031);
        }
    }
    return s/17.;
}
struct Light { float3 diffuse, spec, lit; };
Light shade(texture2d<float> env, float3 N, float3 geom, float3 V, float3 base, float3 emission,
            float rough, float metal, float spec, float gain, float2 coat, float ao, float shadow) {
    float3 deriv = max(abs(dfdx(geom)),abs(dfdy(geom)));
    float rounding = max(deriv.x,max(deriv.y,deriv.z));
    float r = min(1.,max(.0525,rough)+rounding), rc = min(1.,max(.0525,coat.y)+rounding);
    float nv = saturate(dot(N,V)), gv = saturate(dot(geom,V));
    float3 f0 = mix(float3(.04*spec),base,metal), lambert = base*(1.-metal);
    float f90 = mix(spec,1.,metal);
    float3 diffuse = 0, highlight = 0, varnish = 0;
    float3 lamps[] = {normalize(sun),normalize(float3(3.6,4.1,-3.2)),normalize(float3(.3,.15,4))};
    float3 colors[] = {float3(1,.896269,.806952)*2.09*shadow,float3(.539479,.775822,1)*1.55,float3(1,.745404,.539479)*.36};
    for (int i=0; i<3; i++) {
        float3 L = lamps[i], E = colors[i]*saturate(dot(N,L));
        diffuse += E*M_1_PI_F*lambert;
        highlight += E*ggx(L,N,V,r,f0,f90);
        if (coat.x>0.) varnish += colors[i]*saturate(dot(geom,L))*ggx(L,geom,V,rc,float3(.04),1.);
    }
    float2 ab = brdfFit(nv,r);
    float3 single = f0*ab.x+f90*ab.y, avg = f0+(1.-f0)/21.;
    float loss = 1.-ab.x-ab.y;
    float3 multiple = single*avg*loss/(1.-loss*avg);
    float3 bounce = tile(env,N,-2.)*gain;
    float3 total = single+multiple;
    diffuse += bounce*lambert*(1.-max(total.x,max(total.y,total.z)))*ao;
    float so = saturate(pow(nv+ao,exp2(-16.*r-1.))-1.+ao);
    highlight += (radiance(env,N,V,r)*single*gain+bounce*multiple)*so;
    float3 lit = diffuse+highlight+emission;
    if (coat.x>0.) {
        float2 cc = brdfFit(gv,rc);
        varnish += radiance(env,geom,V,rc)*gain*(.04*cc.x+cc.y);
        lit = lit*(1.-coat.x*(.04+.96*fresnel(gv)))+coat.x*varnish;
    }
    return {diffuse,highlight,lit};
}
float3 displayRGB(float3 c) {
    c *= 1.04;
    float x = min(c.x,min(c.y,c.z));
    c -= x<.08 ? x-6.25*x*x : .04;
    float peak = max(c.x,max(c.y,c.z));
    if (peak>=.76) {
        float m = 1.-.0576/(peak-.52);
        c = mix(float3(m),c*(m/peak),1./(1.+.15*(peak-m)));
    }
    return select(12.92*c,1.055*pow(max(0.,c),1./2.4)-.055,c>.0031308);
}

#ifdef FIREWORK
// 柔面光源，保留一点环境反射。用车架坐标算距离，角落缩小后照度不变。
inline float3 festivalLight(float3 position, float3 normal, constant Frame& f) {
    float3 v = f.flare.xyz-position;
    float d = dot(v,v);
    float facing = saturate(.33+.67*dot(normal,v)*rsqrt(d+.12));
    return f.tint.rgb*(f.flare.w*(.09+.91*facing)/(1.+.029*d));
}
#endif
