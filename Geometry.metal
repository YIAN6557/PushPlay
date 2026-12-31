// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
#include <metal_stdlib>
using namespace metal;
struct Material { float4 base, emission, properties, extra; };
struct EyeData { float4 sight, aperture, fold, action; };
struct Frame {
    float4 camera, center, drift, lift, lip, grin;
    EyeData eyes[2];
    float4x4 root;
    float4 stage;
#ifdef FIREWORK
    float4 flare, tint;
#endif
};
struct Object {
    float4x4 model;
    Material material;
    float4 finish;  // 清漆、粗糙度、材质类型、眼睛侧别
    float4 wind;
};
enum Kind { CarBody, Tape, Paper, Cloth, Fur, Paw, Lid, Cornea, Ground, Biscuit, Pane, Glow, Ornament, Confetti, TapeShade };
struct Vertex {
    packed_float3 p;
    packed_short4 n, t;
    packed_float2 uv;
    packed_half4 color;
    uchar4 joints, weights, aux;
    uint morph;
};
struct Varying {
    float4 clip [[position]];
    float3 p [[centroid_perspective]], n [[centroid_perspective]];
    float4 t [[centroid_perspective]], color [[centroid_perspective]];
    float2 uv [[centroid_perspective]], detail [[centroid_perspective]];
    float3 world;
    float2 plate;
};
constant float3 sun = float3(-5.6,10,6.5);

// 以车架为原点，进场和落座时灯距随车架比例换算。
float3 lampSpace(float3 world, float3 bias, float4 stage) {
    float3 z = normalize(sun), x = normalize(cross(float3(0,1,0),z)), y = cross(z,x);
    float3 r = world*stage.x - float3(-6,11,6.5) + bias;
    if (stage.y > 1024.) return float3(dot(x,r)/5.,(dot(y,r)-.7)/3.9,(-dot(z,r)-4.)/20.);
    // 只取原阴影图的 x 384..1151、y 384..1407，不改变像素间距。
    return float3(dot(x,r)/2.5,(dot(y,r)-.7)/2.6+.25,(-dot(z,r)-4.)/20.);
}

// 眼皮的二十二圈共用同一条睑缘。眉弓在额头外侧收平。
constant float2 profile[] = {
    {0,-.023},{0,-.002},{.026,.001},{.077,.002},{.16,.003},{.25,.003},{.34,.002},
    {.43,.001},{.52,0},{.61,0},{.70,0},{.80,0},{.90,0},{1,0}
};
float3 lidPoint(int i, int j, EyeData e, thread float2 &arc) {
    float a = float(i)*(2*M_PI_F/72), u = cos(a), v = sin(a);
    float s = e.fold.x, width = e.aperture.x, top = e.aperture.y;
    float lift = e.action.x, press = e.action.y, wide = e.action.z, shut = e.action.w;
    float x,y,z;
    if (j < 14) {
        float edge = e.fold.y*u + e.fold.z*v*v + v*(v>0 ? top*(1+clamp((.128-top)*4.,0.,.18)*u*u)+e.fold.w*u : e.aperture.z);
        float t = profile[j].x;
        z = u*mix(width,.15,t);
        y = mix(edge,v*.15,t);
        x = sqrt(.191*.191-z*z-y*y)+profile[j].y-e.sight.w*(1.-t);
    } else {
        float reach = .182+.098*pow(max(0.,u),1.3)*(1.-.72*max(0.,v))-.017*min(0.,u)*min(0.,u);
        float h = .013+reach*v, q = (.258+reach*u)/(.742-.345*h-.73*h*h);
        float depth = -.550+(.631-.10*h-1.1*h*h)*sqrt(max(0.,1.-q*q));
        float t = (j-13)*.125, r = mix(.15,reach,t);
        x = mix(sqrt(.191*.191-.15*.15),depth,t*t*(3.-2.*t))-1.27*(reach-.15)*t*(1.-t)*(1.-t);
        y = v*r; z = u*r;
    }
    a = (z-.012+.012*press)/.126;
    float h = .121-.029*a*a-.011*a+(.026-.016*a)*lift-(.029-.024*a)*press+.008*(wide-shut);
    arc = float2(a,(y-h)/(.030-.008*clamp(a,-1.,1.)));
    float b = saturate(1.-dot(arc,arc));
    return float3(x+(.012+.008*lift)*b*b,y,z*s);
}
void eyelid(uint id, EyeData eye, thread float3 &p, thread float3 &n, thread float2 &arc) {
    int i = id%72, j = id/72;
    p = lidPoint(i,j,eye,arc);
    float2 ignored;
    float3 a = lidPoint(i+1,j,eye,ignored)-p, b = lidPoint(i-1,j,eye,ignored)-p;
    n = 0;
    if (j < 21) {
        float3 c = lidPoint(i,j+1,eye,ignored)-p, d = lidPoint(i-1,j+1,eye,ignored)-p;
        n += cross(a,c)+cross(c,d)+cross(d,b);
    }
    if (j > 0) {
        float3 c = lidPoint(i,j-1,eye,ignored)-p, d = lidPoint(i+1,j-1,eye,ignored)-p;
        n += cross(b,c)+cross(c,d)+cross(d,a);
    }
    n = normalize(n)*eye.fold.x;
}

float3 hairLight(float3 p, float3 n, float3 view, float4 flow, float3 col) {
    float kind = 1.+3.*flow.y, t = flow.x;
    float rim = 1.-abs(dot(n,view));
    float wrap = .57+.71*dot(n,float3(-.38,.83,.38));
    float shine = pow(max(0.,dot(n,float3(-.53,.64,.54))),4.);
    float cap = smoothstep(1.73,2.36,p.y)*step(1.5,kind)*(1.-step(3.5,kind));
    float light = (.62+.56*t)*(.94+.12*flow.z)*(.22+.76*max(.08,wrap))*(1.-.53*cap);
    float3 shade = pow(col,2.2)*light;
    shade += col*(.016+.088*shine+.343*rim*rim*(.23+.77*t))*(.77+.61*n.y);
    if (kind<1.5) shade += float3(.027,.028,.029)*smoothstep(.03,.81,wrap);
    if (abs(kind-3.)<.5) shade = float3(.048,.040,.036)*(.76+.24*t+.17*wrap);
    return shade;
}

// 形变先于蒙皮。毛梢沿表情抬起，再叠加惯性。
Varying deform(uint id, device const Vertex *vertices, device const half4 *delta, constant Object &o,
               constant Frame &f, constant float4x4 *bones, constant float *weights) {
    Vertex a = vertices[id];
    int kind = int(o.finish.z);
    float3 p = a.p, n = float3(a.n.xyz)/32767., t = float3(a.t.xyz)/32767.;
    float4 flow = float4(a.aux)/255.;
    float2 detail = float2(flow.x,a.aux.y);
    uint start = a.morph >> 8;
    for (uint i=0; i<(a.morph&255); i++) {
        float4 d = float4(delta[2*(start+i)]);
        float w = kind==Tape ? o.wind[int(d.w)] : weights[int(d.w)];
        p += w*d.xyz;
        n += w*float3(delta[2*(start+i)+1].xyz);
    }
    if (kind==Lid) eyelid(id,f.eyes[int(o.finish.w)],p,n,detail);
    float hair = 1.+3.*flow.y;
    if (kind==Fur) {
        float side = sign(p.z);
        if (hair>3.5) {
            float ear = side>0 ? f.lift.z : f.lift.w;
            p += float3(.038,.018,-.044*side)*ear*smoothstep(2.406,2.828,p.y);
        } else if (hair>1.5 && p.x>.3) {
            float2 u = (float2(abs(p.z),p.y)-float2(.36,1.891))/float2(.19,.094);
            p += float3(.028,.034,side*.014)*exp(-dot(u,u))*(side>0 ? f.lift.x : f.lift.y);
        }
    }
    Varying v;
    v.p = kind==Lid ? p : float3(a.p);
    v.color = float4(a.color); v.uv = a.uv; v.plate = a.uv; v.detail = detail;
    if (kind==Cloth || kind==Fur) {
        float4 w = float4(a.weights)/255.;
        float4x4 skin = bones[a.joints.x]*w.x + bones[a.joints.y]*w.y + bones[a.joints.z]*w.z + bones[a.joints.w]*w.w;
        p = (skin*float4(p,1)).xyz;
        n = (skin*float4(n,0)).xyz;
        t = (skin*float4(t,0)).xyz;
        if (kind==Fur) {
            float breeze = sin(3.2*f.drift.w+7.*a.p.y+6.*a.p.z+flow.z);
            float3 drift = (mix(f.drift.xyz,f.drift.zxy,hair<1.5 ? .43 : 0.)+float3(.046,.025,.033)*breeze)*(.1*flow.w*flow.x*flow.x);
            p += (f.root*float4(drift,0)).xyz;
        }
    }
    float3x3 basis = float3x3(o.model[0].xyz,o.model[1].xyz,o.model[2].xyz);
    n /= float3(dot(basis[0],basis[0]),dot(basis[1],basis[1]),dot(basis[2],basis[2]));
    v.n = normalize(basis*n);
    v.t = float4(basis*t,float(a.t.w)/32767.);
    v.world = (o.model*float4(p,1)).xyz;
    if (kind==Fur) v.color.rgb = hairLight(v.p,v.n,normalize(f.camera.xyz-v.world),flow,v.color.rgb);
    if (kind==Pane) v.p += o.wind.xyz;
    if (kind==Glow) v.p = v.world;
    float k = 1.-v.world.z/f.camera.z;
    float2 projected = v.world.xy-f.center.xy-(f.camera.xy-f.center.xy)*(1.-k);
    v.clip = float4(projected*f.center.zw,.5*k-.055*v.world.z,k);
    return v;
}
#define ATTRS uint id [[vertex_id]], device const Vertex *vertices [[buffer(0)]], device const half4 *delta [[buffer(1)]], constant Object &o [[buffer(2)]], constant Frame &f [[buffer(3)]], constant float4x4 *bones [[buffer(4)]], constant float *weights [[buffer(5)]]
vertex Varying pose(ATTRS) { return deform(id,vertices,delta,o,f,bones,weights); }
vertex float4 cast(ATTRS) {
    float3 p = deform(id,vertices,delta,o,f,bones,weights).world;
    return float4(lampSpace(p,0,f.stage),1);
}
