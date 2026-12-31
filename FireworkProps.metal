// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
enum PropFinish { RedPaper, FlaredFoot, GoldBand, Clay, Socket, Fuse, Bamboo, Incense, Ember };
struct PropVertex { float4 point, normal; };
struct PropPose {
    float4x4 model;
    float3 a, b, c, d;
    float4 parameters;
};
struct PropVarying {
    float4 clip [[position]];
    float3 world [[centroid_perspective]], normal [[centroid_perspective]];
    float2 uv [[centroid_perspective]], parameters [[flat]];
    uint kind [[flat]];
};

vertex PropVarying propVertex(uint id [[vertex_id]], device const PropVertex *mesh [[buffer(0)]],
                              constant PropPose &o [[buffer(1)]], constant Frame &f [[buffer(3)]]) {
    PropVertex v = mesh[id];
    PropVarying out;
    out.kind = uint(v.point.w);
    out.parameters = saturate(o.parameters.xy);
    float3 p = v.point.xyz, n = v.normal.xyz;
    if (out.kind == Fuse) {
        p.y *= 1.-out.parameters.x;
        float t = p.y;
        float3 axis = normalize(o.b+t*(2.*o.c+3.*t*o.d));
        float3 side = float3(axis.y,-axis.x,0.);
        float3 center = o.a+t*(o.b+t*(o.c+t*o.d));
        p = center+side*p.x+float3(0.,0.,p.z);
        n = side*n.x+axis*n.y+float3(0.,0.,n.z);
        out.uv = float2(v.normal.w,t);
    } else {
        out.uv = out.kind == Clay ? p.xz : float2(v.normal.w,p.y);
    }
    out.normal = (o.model*float4(n,0.)).xyz;
    out.world = (o.model*float4(p,1.)).xyz;
    float k = 1.-out.world.z/f.camera.z;
    float2 xy = out.world.xy-f.center.xy-(f.camera.xy-f.center.xy)*(1.-k);
    out.clip = float4(xy*f.center.zw,.5*k-.055*out.world.z,k);
    return out;
}

// 正反两面各压一枚梅花菱章，卷纸接缝放侧面。
float plumStamp(float2 p) {
    p.x *= .94;
    float d = abs(p.x)+abs(p.y);
    float frame = min(abs(d-.199)-.011,abs(d-.174)-.0024);
    float a = atan2(p.x,p.y);
    float angle = round(a*(2.5/M_PI_F))*(M_PI_F*.4);
    float2 axis = float2(sin(angle),cos(angle));
    float2 q = float2(dot(p,float2(axis.y,-axis.x)),dot(p,axis));
    float r = length(p);
    float petal = length((q-float2(0.,.070))*float2(1.,.90))-.041;
    float cut = length((q-float2(0.,.044))*float2(1.8,.62))-.010;
    float flower = min(max(petal,-cut),r-.019);
    return min(frame,flower);
}

float propGrain(float2 uv) {
    float3 seed = fract(floor(uv.xyx)*float3(.1099,.1361,.1377));
    seed += dot(seed,seed.zxy+33.33);
    return fract((seed.x+seed.y)*seed.z)-.5;
}

fragment float4 propSurface(PropVarying v [[stage_in]], constant Frame &f [[buffer(3)]],
                            texture2d<float> env [[texture(4)]], depth2d<float> shadow [[texture(5)]]) {
    if (v.parameters.y == 0.) return float4(0.);
    float3 N = normalize(v.normal), geom = N, V = normalize(f.camera.xyz-v.world);
    float3 base = float3(.12,.005,.008), emission = 0.;
    float rough = .58, metal = 0., ao = 1., spec = .72;
    float angle = v.uv.x, y = v.uv.y, fuse = v.parameters.x;
    float2 uv = v.kind == Clay ? v.uv : float2(angle*(v.kind >= Fuse ? .023 : .215),y);
    float2 stepUV = fwidth(uv);
    float pixel = max(.00015,max(stepUV.x,stepUV.y));
    float fiber = propGrain(uv*float2(265.,608.))*(1.-smoothstep(.0016,.007,pixel));
    float3 foil = float3(1.,.565,.091);
    if (v.kind == RedPaper) {
        float2 p = float2((fract(angle/M_PI_F+.4)-.5)*(.215*M_PI_F),y-.4245);
        float d = plumStamp(p);
        float hem = abs(abs(p.y)-.268)-.0044;
        d = min(d,hem);
        float a = min(.023,.68*pixel);
        float gilt = 1.-smoothstep(-a,a,d);
        // 两排海水纹交错，烫金边压出高低差。远处只保留底色。
        float2 wave = float2(angle*(6./M_PI_F),p.y/.035);
        wave.x += floor(wave.y)*.5;
        wave = float2(fract(wave.x)-.5,fract(wave.y)*.31);
        float2 low = float2(.5-abs(wave.x),wave.y+.31);
        float arc = length(low)<.589 ? length(low) : length(wave);
        float detail = 1.-smoothstep(.003,.013,pixel);
        float relief = cos(53.*arc)*detail;
        float h = .00022*relief*(1.-gilt)+.0011*detail*gilt;
        float3 dx = dfdx(v.world), dy = dfdy(v.world);
        float3 u = cross(dy,N), w = cross(N,dx);
        float det = dot(dx,u);
        float3 slope = u*dfdx(h)+w*dfdy(h);
        N = normalize(N-sign(det)*slope/max(abs(det),3.*length(slope)+1e-10));
        float seam = 1.-smoothstep(.001,.006,abs(p.x+.267));
        base = mix(float3(.51,.006,.011),float3(.92,.017,.012),smoothstep(.08,.84,y));
        float crimp = smoothstep(.794,.819,y)*detail;
        float fold = pow(.5+.5*cos(37.*angle),5.);
        base *= (1.+.16*fiber+.046*relief-.22*seam-.29*fold*crimp);
        float edge = 1.-smoothstep(.283,.295,abs(p.y));
        float rim = smoothstep(.794,.819,y);
        ao = .64+.36*max(edge,rim);
        base = mix(base,foil,gilt);
        metal = .65*gilt;
        rough = mix(.58+.065*relief,.31,gilt)+.1*fiber;
        emission = base*(.064+.23*gilt);
    } else if (v.kind == GoldBand) {
        float edge = abs(abs(abs(y-.4245)-.3215)-.019);
        float line = 1.-smoothstep(.001,.003+min(.01,pixel),edge);
        base = foil*(1.-.34*line+.11*fiber);
        rough = .30+.052*fiber;
        metal = .76;
        emission = base*.24;
    } else if (v.kind == FlaredFoot) {
        base = float3(.32,.009,.014);
        rough = .40;
        ao = .58+.4*smoothstep(.0,.035,y);
    } else if (v.kind == Clay || v.kind == Socket) {
        float r = length(uv-float2(.036,0.));
        float ash = propGrain(uv*127.);
        base = v.kind == Clay ? float3(.20,.043,.014) : float3(.062,.018,.006);
        base *= (.87+.35*ash+.19*fiber)*(1.-.79*smoothstep(.65,1.,fuse));
        base *= .21+.79*smoothstep(.045,.098,r)*(1.-smoothstep(.116,.183,length(uv)));
        rough = .91;
        ao = .53;
    } else if (v.kind == Fuse) {
        float twist = 3.*angle-106.*y;
        float strand = cos(twist)*max(0.,1.-.24*fwidth(twist));
        base = float3(.188,.088,.031)*(.92+.66*strand+.24*fiber);
        float hot = step(.00001,fuse)*smoothstep(.91,.998,y+fuse);
        emission = float3(1.42,.13,.006)*hot;
        rough = .83;
    } else if (v.kind == Bamboo) {
        base = float3(.77,.038,.013);
        if (y>.121 && y<.143) base = foil;
    } else if (v.kind == Incense) {
        float edge = y+.006*cos(5.*angle)+.011*fiber;
        base = mix(float3(.36,.108,.027),float3(.049,.011,.006),smoothstep(.548,.599,edge));
        base += float3(.31,.24,.197)*smoothstep(.597,.615,edge);
        base *= 1.+.34*fiber+.09*sin(angle*9.);
        rough = .86;
    } else {
        float t = smoothstep(.619,.665,y+.006*cos(5.*angle)+.021*fiber);
        base = float3(.048,.002,.001);
        emission = mix(float3(.36,.003,0.),float3(1.47,.195,.009),t);
    }
    float sunLight = shadowAt(shadow,v.world,N,f.stage);
    Light light = shade(env,N,geom,V,base,emission,rough,metal,spec,.92,float2(0.),ao,sunLight);
    float3 lit = light.lit+festivalLight(v.world,N,f)*(.045+.62*base);
    return float4(displayRGB(lit),v.parameters.y);
}
