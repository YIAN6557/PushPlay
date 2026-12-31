// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
// 轨迹在投影平面上展开，芯与焰用同一笔绘制。传给窗口的是预乘颜色。
struct Spark { float4 start, end, tint, style; };
struct Trail {
    float4 clip [[position]];
    float2 local;
    float4 tint [[flat]], style [[flat]];
    float length [[flat]], kind [[flat]], width [[flat]], ratio [[flat]];
};

vertex Trail sparkVertex(uint id [[vertex_id]], uint instance [[instance_id]],
                         device const Spark *sparks [[buffer(0)]], constant Frame &f [[buffer(3)]]) {
    Spark s = sparks[instance];
    Trail v;
    float3 a = s.start.xyz, b = s.end.xyz;
    float2 p = (a.xy-f.camera.xy*a.z/f.camera.z)/(1.-a.z/f.camera.z);
    float2 q = (b.xy-f.camera.xy*b.z/f.camera.z)/(1.-b.z/f.camera.z);
    float2 axis = q-p;
    float len = length(axis);
    float2 normal = len > .00001 ? axis/len : float2(1.,0.);
    float2 side = float2(-normal.y,normal.x);
    float2 corner = float2(id&1,id>>1)*2.-1.;
    int kind = int(s.end.w);
    float r = s.start.w;
    float ratio = 2.*f.camera.w/(f.center.z*f.stage.w);
    if (kind==0 || kind==6) r = max((kind==6 ? 1.24 : .92)/f.camera.w,r);
    float spread = kind==0 || kind==6 ? 2.88 : kind==2 ? 1.75 : 1.;
    float2 xy = corner*float2(.5*len+r*spread,r*spread);
    if (kind==6) xy.x = corner.x*(.5*len+.12/f.camera.w);
    float2 pos = .5*(p+q)+xy.x*normal+xy.y*side;
    float z = max(a.z,b.z)+(kind==4 ? -.01 : .04);
    v.clip = float4((pos-f.center.xy)*f.center.zw,.5-.055*z/(1.-z/f.camera.z),1.);
    v.tint = s.tint;
    v.style = s.style;
    v.kind = s.end.w;
    v.local = xy/r;
    v.length = .5*len/r;
    v.width = r*f.camera.w;
    v.ratio = ratio;
    return v;
}

fragment float4 sparkSurface(Trail v [[stage_in]], constant float4 &box [[buffer(0)]]) {
    float2 p = v.local;
    float3 col = v.tint.rgb;
    float a = v.tint.a;
    int kind = int(v.kind);
    if (kind==0 || kind==2 || kind==6) {
        float2 delta = float2(max(0.,abs(p.x)-v.length),p.y);
        float d = dot(delta,delta);
        if (kind==0 || kind==6) {
            float k = saturate(.5+.5*p.x/max(.001,v.length));
            float taper = mix(v.style.x,1.,k);
            float white = v.style.y*exp(-3.7*d)*(kind==6 ? .64 : .98);
            float core = exp(-1.06*d);
            float corona = exp(-.46*d);
            col = mix(col*float3(.96,.39,.17),col,core);
            col = mix(col,float3(1.,.98,.83),white);
            a *= taper*min(1.,.84*core+.42*corona);
        } else {
            a *= exp(-1.45*d);
        }
    } else if (kind==3) {
        float sn = sin(v.style.z), cs = cos(v.style.z);
        float2 paper = float2(dot(p,float2(cs,sn)),dot(p,float2(-sn,cs)));
        float edge = max(abs(paper.x)-.77,abs(paper.y)-v.style.x*.64);
        a *= saturate(.5-edge*v.width);
        col *= (.55+.45*v.style.y)*(.92+.08*sign(paper.y));
    } else if (kind==4) {
        p.y *= 4.72;
        a *= max(0.,exp(-2.96*dot(p,p))-.05);
    } else {
        float d = dot(p,p);
        float radial = exp(-7.*sqrt(d));
        float shine = exp(-120.*d);
        if (kind==5) {
            float2 rays = abs(float2(.97*p.x+.24*p.y,.97*p.y-.24*p.x));
            float cross = exp(-34.*min(rays.x,rays.y))*(1.-smoothstep(.05,.97,max(rays.x,rays.y)));
            shine += .49*cross;
        }
        col = mix(col,float3(1.,1.,.88),saturate(shine*1.52));
        a *= saturate(1.85*radial+shine);
    }
    // 只在可用区最外缘软收尾，给紧贴地面的接触影留少许空间。
    float2 edge = v.clip.xy/v.ratio;
    float2 room = min(edge-box.xy,box.zw-edge);
    if (kind!=4) a *= smoothstep(0.,4.,min(room.x,room.y));
    return float4(col*a,a);
}
