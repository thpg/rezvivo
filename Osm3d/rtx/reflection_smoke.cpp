// Deterministic, hidden OpenGL/Vulkan reflection and interop regression.
#include <windows.h>
#include <GL/gl.h>
#include <array>
#include <vector>
#include <cstdio>
#include <cstdint>
#include <cmath>
#include <cwchar>
#include <algorithm>
struct Surface {float n[4],c[4],uv[12];};
struct Camera {float p[16],v[16],sun[4],h[4],z[4],range[4];};
struct Zone {float o[4],u[4],v[4],r[4];};
int wmain(int argc,wchar_t** argv){
 const bool parkedOnly=(argc==5||argc==6)&&wcscmp(argv[4],L"--parked")==0;
 const bool viewTest=parkedOnly&&argc==6;
 if(argc!=4&&!parkedOnly)return 2;
 WNDCLASSW wc{};wc.lpfnWndProc=DefWindowProcW;wc.hInstance=GetModuleHandle(nullptr);wc.lpszClassName=L"RezvivoReflectionTest";wc.style=CS_OWNDC;RegisterClassW(&wc);
 HWND window=CreateWindowW(wc.lpszClassName,L"",WS_POPUP,0,0,2,2,nullptr,nullptr,wc.hInstance,nullptr);HDC dc=GetDC(window);
 PIXELFORMATDESCRIPTOR pf{};pf.nSize=sizeof(pf);pf.nVersion=1;pf.dwFlags=PFD_DRAW_TO_WINDOW|PFD_SUPPORT_OPENGL|PFD_DOUBLEBUFFER;pf.iPixelType=PFD_TYPE_RGBA;pf.cColorBits=32;pf.cDepthBits=24;
 SetPixelFormat(dc,ChoosePixelFormat(dc,&pf),&pf);HGLRC rc=wglCreateContext(dc);wglMakeCurrent(dc,rc);
 HMODULE lib=LoadLibraryW(argv[1]);if(!lib)return 3;
#define FN(n,ret,...) auto n=reinterpret_cast<ret(__cdecl*)(__VA_ARGS__)>(GetProcAddress(lib,#n));if(!n)return 4
 FN(rzrt_create,void*,const wchar_t*,uint32_t,uint32_t,uint32_t);FN(rzrt_destroy,void,void*);FN(rzrt_error,const char*);
 FN(rzrt_scene_materials,int,void*,const float*,uint32_t,const void*,uint32_t,uint64_t,const Surface*);
 FN(rzrt_world_visibility,void,void*,uint32_t);
 FN(rzrt_begin_building_range,int,void*);
 FN(rzrt_scene_begin,int,void*,int);FN(rzrt_mesh_begin,int,void*,uint32_t,uint32_t,uint32_t);FN(rzrt_mesh_end,int,void*);
 FN(rzrt_scene_chunk,int,void*,const float*,uint32_t,const Surface*);FN(rzrt_scene_commit,int,void*,const void*,uint32_t,uint64_t);
 FN(rzrt_cache_stat,uint64_t,void*,uint32_t);
 FN(rzrt_trace,int,void*,const Zone*,uint64_t);
 FN(rzrt_output,GLuint,void*);FN(rzrt_ground_triangles,uint32_t,void*);
 FN(rzrt_frame_waits,uint64_t,void*);
 FN(rzrt_reflection_size,int,void*,const wchar_t*,uint32_t,uint32_t);FN(rzrt_reflection_texture,GLuint,void*,int);FN(rzrt_reflect,int,void*,const Camera*,uint64_t);
 using ParkedModelFn=int(__cdecl*)(void*,uint32_t,uint32_t);
 using ParkedPlaceFn=int(__cdecl*)(void*,uint32_t,const float*,const float*);
 using MeshIdentityFn=int(__cdecl*)(void*,uint32_t,uint32_t,uint32_t,uint64_t);
 using MeshReuseFn=int(__cdecl*)(void*,uint64_t);
 using VisibilityFn=void(__cdecl*)(void*,float);
 auto limitParked=reinterpret_cast<VisibilityFn>(GetProcAddress(lib,"rzrt_parked_visibility"));
 auto parkedModel=reinterpret_cast<ParkedModelFn>(GetProcAddress(lib,"rzrt_parked_model"));
 auto placeParked=reinterpret_cast<ParkedPlaceFn>(GetProcAddress(lib,"rzrt_parked_place"));
 auto meshIdentity=reinterpret_cast<MeshIdentityFn>(GetProcAddress(lib,"rzrt_mesh_begin_identity"));
 auto meshReuse=reinterpret_cast<MeshReuseFn>(GetProcAddress(lib,"rzrt_mesh_reuse"));
#undef FN
 auto testParked=[&](void* c,int cycle){
  if(!parkedModel||!placeParked||!meshIdentity||!meshReuse){
   puts("missing parked BLAS exports");return false;
  }
  auto check=[&](bool passed,const char* step){
   if(!passed)printf("parked cycle=%d FAIL %s: %s\n",cycle,step,rzrt_error());
   return passed;
  };
  if(viewTest){
   if(!check(limitParked!=nullptr,"parked per-view visibility"))return false;
   limitParked(c,0);
  }
  const float vertices[]={
   -.4f,-.23f,0, .4f,-.23f,0, .4f,.23f,0,
   -.4f,-.23f,0, .4f,.23f,0, -.4f,.23f,0
  };
  Surface paint[2]{};
  for(auto& s:paint){s.n[2]=-1;s.c[0]=.6f;s.c[1]=s.c[2]=.1f;s.c[3]=1;}
  const float groundVertices[]={10,10,1, 11,10,1, 10,11,1};
  Surface ground{};ground.n[2]=-1;ground.n[3]=-1;
  constexpr float cosine=.866025404f,sine=.5f;
  const float left[]={1,0,0,-.55f, 0,1,0,0, 0,0,1,2};
  const float right[]={cosine,0,sine,.55f, 0,1,0,0, -sine,0,cosine,2.4f};
  const float originalTone[]={1,0,1,1},greenTone[]={-.5f,cosine,1,.75f};
  const uint64_t leftTile=42,rightTile=43;
  if(!check(rzrt_scene_begin(c,0)&&parkedModel(c,UINT32_MAX,2)==-1,"invalid model index")||
     !check(parkedModel(c,0,2)==0,"cold model miss")||
     !check(rzrt_scene_chunk(c,vertices,2,paint)&&rzrt_mesh_end(c),"model upload")||
     !check(parkedModel(c,0,2)==1,"in-context model hit")||
     !check(meshIdentity(c,4,0,1,leftTile)&&rzrt_scene_chunk(c,groundVertices,1,&ground)&&
        placeParked(c,0,left,originalTone)&&rzrt_mesh_end(c),"near-empty ground tile")||
     !check(meshIdentity(c,0,0,0,rightTile)&&placeParked(c,0,right,greenTone)&&
        rzrt_mesh_end(c),"placement-only tile")||
     !check(rzrt_scene_commit(c,nullptr,0,1),"initial commit"))return false;

  std::array<Zone,4> zones{};
  for(auto& z:zones){z.o[0]=z.o[1]=-1;z.u[0]=z.v[1]=2;z.r[2]=1;z.r[3]=10;}
  std::vector<float> depths(128*128);
  auto collectShadows=[&](uint64_t id){
   int ready=0;
   for(int i=0;i<2000&&ready==0;++i){
    ready=rzrt_trace(c,zones.data(),id);glFlush();if(!ready)Sleep(1);
   }
   if(!check(ready==1,"publish snapshot"))return false;
   glBindTexture(GL_TEXTURE_2D,rzrt_output(c));
   glGetTexImage(GL_TEXTURE_2D,0,GL_RED,GL_FLOAT,depths.data());
   return check(glGetError()==GL_NO_ERROR,"shadow readback")&&
      check(rzrt_ground_triangles(c)==1&&rzrt_cache_stat(c,9)==2&&
        rzrt_cache_stat(c,10)==2&&rzrt_cache_stat(c,11)==4,"ground and parked counters");
  };
  if(!collectShadows(1))return false;
  int shadowMismatches=0;
  for(int y=0;y<128;++y)for(int x=0;x<128;++x){
   const float wx=-1+(float(x%64)+.5f)/32.f,wy=-1+(float(y%64)+.5f)/32.f;
   const float u=(wx-.55f)/cosine;
   float want=1;
   if(std::abs(wy)<.23f){
    if(std::abs(wx+.55f)<.4f)want=.2f;
    if(std::abs(u)<.4f)want=(2.4f-sine*u)/10;
   }
   if(std::abs(depths[y*128+x]-want)>.0002f)++shadowMismatches;
  }
  if(!check(shadowMismatches==0,"translated and tilted shadow pixels")){
   printf("shadow mismatches=%d\n",shadowMismatches);return false;
  }
  const auto originalDepth=depths;
  const uint64_t buildCount=rzrt_cache_stat(c,1),early=rzrt_cache_stat(c,8);
  if(!check(rzrt_scene_begin(c,0)&&parkedModel(c,0,2)==1&&
       meshReuse(c,leftTile)==1&&meshReuse(c,rightTile)==1&&rzrt_scene_commit(c,nullptr,0,2),
       "prototype and tile identity reuse")||
     !collectShadows(2)||!check(depths==originalDepth&&rzrt_cache_stat(c,1)==buildCount&&
       rzrt_cache_stat(c,8)==early+2,"reuse preserves depth without mesh builds")||
     !check(rzrt_scene_begin(c,1)&&rzrt_scene_commit(c,nullptr,0,3),"reuse static snapshot")||
     !collectShadows(3)||!check(depths==originalDepth,"static reuse preserves placements"))return false;

  constexpr int size=64;
  Camera camera{};
  for(int i=0;i<4;++i){camera.p[i*5]=1;camera.v[i*5]=1;}
  camera.range[0]=.1f;camera.range[1]=.9f;
  if(!check(rzrt_reflection_size(c,argv[3],size,size),"reflection target"))return false;
  std::vector<float> normal(size*size*4),depth(size*size,.325f),pixels(size*size*4);
  for(int i=0;i<size*size;++i){
   normal[i*4]=normal[i*4+1]=.5f;normal[i*4+2]=normal[i*4+3]=1;
  }
  glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,0));
  glTexSubImage2D(GL_TEXTURE_2D,0,0,0,size,size,GL_RGBA,GL_FLOAT,normal.data());
  glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,1));
  glTexSubImage2D(GL_TEXTURE_2D,0,0,0,size,size,GL_DEPTH_COMPONENT,GL_FLOAT,depth.data());
  auto renderReflection=[&](float sunlight){
   camera.sun[0]=sunlight;
   int r=0;
   for(int i=0;i<1000&&r==0;++i){r=rzrt_reflect(c,&camera,3);glFlush();if(!r)Sleep(1);}
   if(!check(r==1,"reflect parked snapshot"))return false;
   glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,2));
   glGetTexImage(GL_TEXTURE_2D,0,GL_RGBA,GL_FLOAT,pixels.data());
   return check(glGetError()==GL_NO_ERROR,"reflection readback");
  };
  const size_t a=(31*size+29)*4,b=(31*size+35)*4,gap=(31*size+31)*4;
  if(!renderReflection(-1))return false;
  const float leftRed=pixels[a],rightGreen=pixels[b+1];
  if(!check(pixels[a+3]>.99f&&pixels[b+3]>.99f&&pixels[gap+3]<.01f,
       "reflection hit/miss coverage")||
     !check(leftRed>pixels[a+1]*2&&rightGreen>pixels[b]*2,
       "shared model independent paint tones")||
     !renderReflection(1)||
     !check(std::abs(leftRed-pixels[a])<.002f&&rightGreen>pixels[b+1]*2,
       "reflected normal rotates with instance")){
   printf("parked reflection L red lit/unlit=%g/%g R green lit/unlit=%g/%g\n",
     leftRed,pixels[a],rightGreen,pixels[b+1]);return false;
  }
  if(viewTest){
   limitParked(c,.12f);
   if(!renderReflection(-1)||!check(pixels[a+3]>.99f&&pixels[b+3]<.01f,"near reflection only"))return false;
   limitParked(c,-1);
   if(!renderReflection(-1)||!check(pixels[a+3]<.01f&&pixels[b+3]<.01f,"no reflected parked models"))return false;
   limitParked(c,0);
   if(!renderReflection(-1)||!check(pixels[a+3]>.99f&&pixels[b+3]>.99f,"both reflections restored"))return false;
#define FN(n,ret,...) auto n=reinterpret_cast<ret(__cdecl*)(__VA_ARGS__)>(GetProcAddress(lib,#n));if(!n)return false
   FN(rzrt_screen_size,int,void*,const wchar_t*,uint32_t,uint32_t);
   FN(rzrt_screen_texture,GLuint,void*,int);
   FN(rzrt_screen_trace,int,void*,const Camera*,uint64_t);
#undef FN
   if(!check(rzrt_screen_size(c,argv[5],size,size)>0,"screen size"))return false;
   // At z=-1 the centres now straddle the one-metre range plus model radius.
   camera.p[10]=2;camera.p[14]=2;camera.v[14]=-1;
   camera.sun[0]=0;camera.sun[2]=1;camera.z[1]=10;camera.z[2]=1;
   std::fill(depth.begin(),depth.end(),.5f);
   std::vector<unsigned char> image(size*size);
   for(float range:{0.f,1.f,-1.f,1.f,0.f}){
    limitParked(c,range);
    glBindTexture(GL_TEXTURE_2D,rzrt_screen_texture(c,0));
    glTexSubImage2D(GL_TEXTURE_2D,0,0,0,size,size,GL_DEPTH_COMPONENT,GL_FLOAT,depth.data());
    if(!check(rzrt_screen_trace(c,&camera,3)==1,"screen trace"))return false;
    glBindTexture(GL_TEXTURE_2D,rzrt_screen_texture(c,1));
    glGetTexImage(GL_TEXTURE_2D,0,GL_RED,GL_UNSIGNED_BYTE,image.data());
    if(!check(glGetError()==GL_NO_ERROR,"screen readback"))return false;
    int bad=0;
    for(int y=0;y<size;++y)for(int x=0;x<size;++x){
     const float px=(x+.5f)/32.f-1,py=(y+.5f)/32.f-1;
     const bool leftHit=range>=0&&std::abs(px+.55f)<.4f;
     const bool rightHit=range==0&&std::abs(px-.55f)<cosine*.4f;
     const int expected=std::abs(py)<.23f&&(leftHit||rightHit)?255:0;
     if(std::abs(int(image[y*size+x])-expected)>1)++bad;
    }
    if(bad){printf("range=%g shadow differences=%d\n",range,bad);return false;}
   }
   if(!check(rzrt_cache_stat(c,1)==buildCount,"view changes must reuse the BLAS"))return false;
   puts("parked view masks: reflection=3 shadow_pixels=20480 PASS");
  }
  printf("parked cycle=%d placements=%llu unique=%llu logical=%llu "
    "shadow_pixels=%zu identity_reuses=2 tone_and_rotated_normal=PASS\n",
    cycle,rzrt_cache_stat(c,9),rzrt_cache_stat(c,10),rzrt_cache_stat(c,11),depths.size());
  return true;
 };
 int exitCode=0;
 for(int cycle=0;cycle<(parkedOnly?3:4);++cycle){
  void* c=rzrt_create(argv[2],128,16,4);if(!c){puts(rzrt_error());exitCode=5;break;}
  if(parkedOnly){
   if(!testParked(c,cycle))exitCode=21;
   rzrt_destroy(c);
   if(exitCode)break;
   continue;
  }
  const float xyz[]={-10,-10,2,10,-10,2,10,10,2,-10,-10,2,10,10,2,-10,10,2};
  Surface material[2]{};for(auto& s:material){s.n[2]=-1;s.c[0]=.7f;s.c[1]=.1f;s.c[2]=.1f;}
  auto uploadScene=[&](uint64_t id){
   if(cycle==0)return rzrt_scene_materials(c,xyz,2,nullptr,0,id,material)!=0;
   if(cycle==3 && id==1){
    return rzrt_scene_begin(c,0)&&rzrt_mesh_begin(c,2,0,0)&&rzrt_begin_building_range(c)&&
      rzrt_scene_chunk(c,xyz,2,material)&&rzrt_mesh_end(c)&&rzrt_scene_commit(c,nullptr,0,id);
   }
   if(cycle==2){
    // Exercise asynchronous BLAS compaction, without changing visible pixels.
    const uint32_t n=131074;
    std::vector<float> vertices(size_t(n)*9);std::copy(xyz,xyz+18,vertices.begin());
    std::vector<Surface> surfaces(n,material[0]);
    for(uint32_t i=2;i<n;++i){
     float x=100.f+float(i%512)*.05f,y=100.f+float(i/512)*.05f;
     float triangle[]={x,y,2,x+.03f,y,2,x,y+.03f,2};std::copy(triangle,triangle+9,vertices.begin()+size_t(i)*9);
    }
    if(!rzrt_scene_begin(c,0)||!rzrt_mesh_begin(c,n+6,0,material[0].n[3]<0?n:0))return false;
    for(uint32_t i=0;i<n;i+=65536)
     if(!rzrt_scene_chunk(c,vertices.data()+size_t(i)*9,std::min(65536u,n-i),surfaces.data()+i))return false;
    return rzrt_mesh_end(c)&&rzrt_scene_commit(c,nullptr,0,id);
   }
   // Capacity is deliberately larger than the actual mesh. Ground occupies
   // the tail; its reflection material offset must not assume opaqueCount.
   return rzrt_scene_begin(c,0)&&rzrt_mesh_begin(c,4,0,material[0].n[3]<0?2:0)&&
    rzrt_scene_chunk(c,xyz,1,material)&&rzrt_scene_chunk(c,xyz+9,1,material+1)&&
    rzrt_mesh_end(c)&&rzrt_scene_commit(c,nullptr,0,id);
  };
  if(!uploadScene(1)){puts(rzrt_error());exitCode=6;}
  std::array<Zone,4> zones{};for(auto& z:zones){z.o[0]=-10;z.o[1]=-10;z.u[0]=20;z.v[1]=20;z.r[2]=1;z.r[3]=10;}
  for(int tries=0;tries<1000;++tries){if(rzrt_trace(c,zones.data(),1)>0)break;glFlush();Sleep(1);}
  Camera camera{};for(int i=0;i<4;++i){camera.p[i*5]=1;camera.v[i*5]=1;}camera.sun[2]=-1;camera.range[0]=.1f;camera.range[1]=.9f;
  int mismatches=0,frames=0;
  for(int frame=0;frame<12&&!exitCode;++frame){
   int width=frame<6?16:32,height=16;
   if(!rzrt_reflection_size(c,argv[3],width,height)){puts(rzrt_error());exitCode=7;break;}
   std::vector<float> normal(width*height*4),depth(width*height,.325f),result(width*height*4);
   for(int y=0;y<height;++y)for(int x=0;x<width;++x){int i=(y*width+x)*4;normal[i]=.5f;normal[i+1]=.5f;normal[i+2]=1;normal[i+3]=x<width/2?1.f:0.f;}
   glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,0));glTexSubImage2D(GL_TEXTURE_2D,0,0,0,width,height,GL_RGBA,GL_FLOAT,normal.data());
   glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,1));glTexSubImage2D(GL_TEXTURE_2D,0,0,0,width,height,GL_DEPTH_COMPONENT,GL_FLOAT,depth.data());
   int r=0;for(int tries=0;tries<1000&&r==0;++tries){r=rzrt_reflect(c,&camera,1);glFlush();if(r==0)Sleep(1);}
   if(r<1){puts(rzrt_error());exitCode=8;break;}
   glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,2));glGetTexImage(GL_TEXTURE_2D,0,GL_RGBA,GL_FLOAT,result.data());
   for(int y=0;y<height;++y)for(int x=0;x<width;++x){int i=(y*width+x)*4;bool hit=x<width/2;
    if(std::abs(result[i+3]-(hit?1.f:0.f))>.001f || (hit && result[i]<result[i+1]*2.f))++mismatches;}
   if(cycle==3){
    for(uint32_t mask : {98u,114u}){
     rzrt_world_visibility(c,mask);
     if(rzrt_reflect(c,&camera,1)!=1){exitCode=22;break;}
     glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,2));
     glGetTexImage(GL_TEXTURE_2D,0,GL_RGBA,GL_FLOAT,result.data());
     for(int y=0;y<height;++y)for(int x=0;x<width;++x){
      bool hit=mask==114u && x<width/2;
      if(std::abs(result[(y*width+x)*4+3]-(hit?1.f:0.f))>.001f)++mismatches;
     }
    }
   }
   if(rzrt_reflect(c,&camera,999)!=0){exitCode=9;break;}
   rzrt_trace(c,zones.data(),1);++frames;
  }
  // A reflection-only surface must appear in reflections and NEVER in shadow
  // depth. Alternate many jobs without a readback/finish between every job.
  for(auto& s:material){s.n[3]=-1;s.c[0]=.05f;s.c[1]=.6f;}
  if(!uploadScene(2))exitCode=11;
  int ready=0;for(int n=0;n<1000&&!ready;++n){ready=rzrt_trace(c,zones.data(),2);glFlush();if(!ready)Sleep(1);}
  if(ready!=1||rzrt_ground_triangles(c)!=(cycle==2?131074u:2u))exitCode=12;
  for(int n=0;n<180&&!exitCode;++n){
    camera.v[12]=.01f*std::sin(n*.1f);
    if(rzrt_trace(c,zones.data(),2)!=1||rzrt_reflect(c,&camera,2)!=1)exitCode=13;
  }
  std::vector<float> reflection(32*16*4),shadow(128*128);
  glBindTexture(GL_TEXTURE_2D,rzrt_reflection_texture(c,2));glGetTexImage(GL_TEXTURE_2D,0,GL_RGBA,GL_FLOAT,reflection.data());
  glBindTexture(GL_TEXTURE_2D,rzrt_output(c));glGetTexImage(GL_TEXTURE_2D,0,GL_RED,GL_FLOAT,shadow.data());
  if(reflection[1]<reflection[0]*2||reflection[3]<.99f)++mismatches;
  for(float d:shadow)if(std::abs(d-1.f)>.00001f)++mismatches;
  unsigned glError=glGetError();printf("cycle=%d frames=%d stress=180 mismatch=%d GL=%u waits=%llu (resize, scene replacement, ground, no-readback stress)\n",cycle,frames,mismatches,glError,rzrt_frame_waits(c));
  printf("compacted=%llu saved=%llu bytes\n",rzrt_cache_stat(c,6),rzrt_cache_stat(c,7));
  if(mismatches||glError)exitCode=10;rzrt_destroy(c);if(exitCode)break;
 }
 FreeLibrary(lib);wglMakeCurrent(nullptr,nullptr);wglDeleteContext(rc);ReleaseDC(window,dc);DestroyWindow(window);return exitCode;
}
