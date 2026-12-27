#include <CoreAudio/AudioServerPlugIn.h>
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <mach/mach_time.h>
static CFPropertyListRef stored = NULL;
static OSStatus H_Props(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a){ printf("  [host] PropertiesChanged obj=%u sel=%.4s\n", o, (char[]){a[0].mSelector>>24,a[0].mSelector>>16,a[0].mSelector>>8,a[0].mSelector,0}); return 0; }
static OSStatus H_Copy(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *d){ if(!stored) return -1; *d=CFRetain(stored); return 0; }
static OSStatus H_Write(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef d){ if(stored) CFRelease(stored); stored=CFRetain(d); return 0; }
static OSStatus H_Del(AudioServerPlugInHostRef h, CFStringRef k){ return 0; }
static OSStatus H_Req(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void*i){ printf("  [host] config change request\n"); return 0; }
static OSStatus H_Ask(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void*i){ return 0; }
#define CHECK(c) do{ if(!(c)){ printf("FAIL line %d: %s\n", __LINE__, #c); fails++; } else passes++; }while(0)
int main(int argc,char**argv){
  int fails=0,passes=0;
  void *lib=dlopen(argv[1],RTLD_NOW); if(!lib){printf("dlopen: %s\n",dlerror());return 1;}
  void *(*create)(CFAllocatorRef,CFUUIDRef)=dlsym(lib,"CutoutAudio_Create");
  AudioServerPlugInDriverRef drv=create(NULL,kAudioServerPlugInTypeUUID); CHECK(drv);
  AudioServerPlugInDriverInterface *i=*drv;
  AudioServerPlugInHostInterface hi={H_Props,H_Copy,H_Write,H_Del,H_Req};

  CHECK(i->Initialize(drv,&hi)==0);
  AudioObjectPropertyAddress devs={kAudioPlugInPropertyDeviceList,0,0};
  UInt32 sz=0; CHECK(i->GetPropertyDataSize(drv,1,0,&devs,0,NULL,&sz)==0); CHECK(sz==0);
  // config
  const void *k[]={CFSTR("uid"),CFSTR("name")};
  const void *v1[]={CFSTR("cutout.virtual.A"),CFSTR("Virtual Speaker 1")};
  CFDictionaryRef e=CFDictionaryCreate(NULL,k,v1,2,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
  CFArrayRef list=CFArrayCreate(NULL,(const void*[]){e},1,&kCFTypeArrayCallBacks);
  AudioObjectPropertyAddress cfg={0x63747863,0,0};
  CHECK(i->SetPropertyData(drv,1,0,&cfg,0,NULL,sizeof(list),&list)==0);
  CHECK(i->GetPropertyDataSize(drv,1,0,&devs,0,NULL,&sz)==0); CHECK(sz==4);
  AudioObjectID dev=0; UInt32 got=0; CHECK(i->GetPropertyData(drv,1,0,&devs,0,NULL,4,&got,&dev)==0); CHECK(dev>=100);
  // name, streams
  AudioObjectPropertyAddress nm={kAudioObjectPropertyName,0,0}; CFStringRef name=NULL;
  CHECK(i->GetPropertyData(drv,dev,0,&nm,0,NULL,8,&got,&name)==0); char buf[64]; CFStringGetCString(name,buf,64,kCFStringEncodingUTF8); CHECK(!strcmp(buf,"Virtual Speaker 1"));
  AudioObjectPropertyAddress st={kAudioDevicePropertyStreams,kAudioObjectPropertyScopeGlobal,0}; AudioObjectID ids[2];
  CHECK(i->GetPropertyData(drv,dev,0,&st,0,NULL,8,&got,ids)==0); CHECK(got==8);
  CHECK(i->HasProperty(drv,ids[0],0,&(AudioObjectPropertyAddress){kAudioStreamPropertyVirtualFormat,0,0}));
  AudioStreamBasicDescription f; CHECK(i->GetPropertyData(drv,ids[0],0,&(AudioObjectPropertyAddress){kAudioStreamPropertyVirtualFormat,0,0},0,NULL,sizeof f,&got,&f)==0); CHECK(f.mChannelsPerFrame==2 && f.mSampleRate==48000);
  // translate uid
  AudioObjectPropertyAddress tr={kAudioPlugInPropertyTranslateUIDToDevice,0,0}; CFStringRef q=CFSTR("cutout.virtual.A"); AudioObjectID found=0;
  CHECK(i->GetPropertyData(drv,1,0,&tr,sizeof q,&q,4,&got,&found)==0); CHECK(found==dev);
  // IO loopback
  CHECK(i->StartIO(drv,dev,1)==0); CHECK(i->StartIO(drv,dev,2)==0);
  Float64 sample; UInt64 host,seed; CHECK(i->GetZeroTimeStamp(drv,dev,1,&sample,&host,&seed)==0);
  float out[512*2], in[512*2];
  for(int n=0;n<512;n++){ out[2*n]=n/512.0f; out[2*n+1]=-n/512.0f; }
  AudioServerPlugInIOCycleInfo cy; memset(&cy,0,sizeof cy);
  cy.mOutputTime.mSampleTime=1000; cy.mInputTime.mSampleTime=1000;
  CHECK(i->DoIOOperation(drv,dev,ids[1],1,kAudioServerPlugInIOOperationWriteMix,512,&cy,out,NULL)==0);
  CHECK(i->DoIOOperation(drv,dev,ids[0],2,kAudioServerPlugInIOOperationReadInput,512,&cy,in,NULL)==0);
  CHECK(memcmp(in,out,sizeof out)==0);
  // never-written region reads silence, and a read ahead of the write is silent
  cy.mInputTime.mSampleTime=5000; CHECK(i->DoIOOperation(drv,dev,ids[0],2,kAudioServerPlugInIOOperationReadInput,512,&cy,in,NULL)==0);
  int z=1; for(int n=0;n<1024;n++) if(in[n]!=0) z=0; CHECK(z);
  // read of data older than the ring is silent
  cy.mOutputTime.mSampleTime=1000+70000; CHECK(i->DoIOOperation(drv,dev,ids[1],1,kAudioServerPlugInIOOperationWriteMix,512,&cy,out,NULL)==0);
  cy.mInputTime.mSampleTime=1000; CHECK(i->DoIOOperation(drv,dev,ids[0],2,kAudioServerPlugInIOOperationReadInput,512,&cy,in,NULL)==0);
  z=1; for(int n=0;n<1024;n++) if(in[n]!=0) z=0; CHECK(z);
  CHECK(i->StopIO(drv,dev,1)==0); CHECK(i->StopIO(drv,dev,2)==0);
  // rename keeps the device
  const void *v2[]={CFSTR("cutout.virtual.A"),CFSTR("Renamed")};
  CFDictionaryRef e2=CFDictionaryCreate(NULL,k,v2,2,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
  CFArrayRef l2=CFArrayCreate(NULL,(const void*[]){e2},1,&kCFTypeArrayCallBacks);
  CHECK(i->SetPropertyData(drv,1,0,&cfg,0,NULL,sizeof l2,&l2)==0);
  AudioObjectID dev2=0; i->GetPropertyData(drv,1,0,&devs,0,NULL,4,&got,&dev2); CHECK(dev2==dev);
  // config readback
  CFPropertyListRef back=NULL; CHECK(i->GetPropertyData(drv,1,0,&cfg,0,NULL,8,&got,&back)==0 && back && CFArrayGetCount(back)==1);
  // persistence: a second driver instance reading storage would need a fresh process; check stored data exists
  CHECK(stored!=NULL);
  // removal
  CFArrayRef none=CFArrayCreate(NULL,NULL,0,&kCFTypeArrayCallBacks);
  CHECK(i->SetPropertyData(drv,1,0,&cfg,0,NULL,sizeof none,&none)==0);
  CHECK(i->GetPropertyDataSize(drv,1,0,&devs,0,NULL,&sz)==0); CHECK(sz==0);
  CHECK(i->HasProperty(drv,dev,0,&nm)==0);
  // bad input does not crash
  CFStringRef bad=CFSTR("nope"); CHECK(i->SetPropertyData(drv,1,0,&cfg,0,NULL,sizeof bad,&bad)!=0);
  printf("%d passed, %d failed\n",passes,fails); return fails?1:0;
}
