#include "Live.h"
#include <sys/sysctl.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/route.h>
#include <net/if_dl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <math.h>
#include <pthread.h>

int WLProcesses(WLProc *items,int capacity) {
    pid_t *ids=calloc(capacity,sizeof(pid_t));
    if(!ids) return 0;
    int n=proc_listallpids(ids,capacity*sizeof(pid_t)), j=0;
    for(int i=0;i<n && i<capacity;i++){
        if(ids[i]<=0) continue;
        struct rusage_info_v6 usage={0};
        if(proc_pid_rusage(ids[i],RUSAGE_INFO_V6,(rusage_info_t *)&usage)!=0) continue;
        struct proc_bsdinfo b={0};
        if(proc_pidinfo(ids[i],PROC_PIDTBSDINFO,0,&b,sizeof(b))!=(int)sizeof(b)) continue;
        WLProc *x=&items[j++];
        x->pid=ids[i]; x->parent=b.pbi_ppid; x->started=b.pbi_start_tvsec; x->birth=usage.ri_proc_start_abstime;
        x->cpu=usage.ri_user_time+usage.ri_system_time;
        x->mem=usage.ri_phys_footprint; x->energy=usage.ri_energy_nj;
        x->written=usage.ri_diskio_byteswritten; x->read=usage.ri_diskio_bytesread;
        x->wakeups=usage.ri_interrupt_wkups;
        const char *label=b.pbi_name[0] ? b.pbi_name:b.pbi_comm;
        size_t nbytes=b.pbi_name[0] ? sizeof(b.pbi_name):sizeof(b.pbi_comm);
        size_t used=strnlen(label,nbytes);
        if(used>=sizeof(x->name)) used=sizeof(x->name)-1;
        memcpy(x->name,label,used);
        x->name[used]='\0';
    }
    free(ids); return j;
}

// Count physical Ethernet/Wi-Fi interfaces only. No endpoints or payloads.
static void network(WLHost *o) {
    int mib[]={CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0};
    size_t len=0;
    if(sysctl(mib,6,NULL,&len,NULL,0) || !len || len>16777216) return;
    char *buf=malloc(len);
    if(!buf) return;
    if(!sysctl(mib,6,buf,&len,NULL,0)) {
        for(size_t pos=0;pos+sizeof(struct rt_msghdr)<=len;){
            const struct rt_msghdr *hdr=(const void*)(buf+pos);
            if(!hdr->rtm_msglen || hdr->rtm_msglen>len-pos) break;
            if(hdr->rtm_type==RTM_IFINFO2 && hdr->rtm_msglen>=sizeof(struct if_msghdr2)){
                struct if_msghdr2 msg;
                memcpy(&msg,buf+pos,sizeof(msg));
                char name[IFNAMSIZ]={0};
                if((msg.ifm_flags&IFF_UP) && (msg.ifm_flags&IFF_RUNNING) &&
                    if_indextoname(msg.ifm_index,name) && !strncmp(name,"en",2) && name[2]>='0' && name[2]<='9'){
                    o->links++;o->linkMask|=1ULL<<(msg.ifm_index%64);
                    o->rx+=msg.ifm_data.ifi_ibytes; o->tx+=msg.ifm_data.ifi_obytes;
                }
            }
            pos+=hdr->rtm_msglen;
        }
    }
    free(buf);
}

// Optional Apple Silicon counter groups. Resolve dynamically so other
// macOS builds can still run every independent monitor if the ABI is absent.
typedef CFDictionaryRef Row;
typedef struct {
    CFMutableDictionaryRef selected, subscribed;
    CFTypeRef sub;
    Row last;
} WLGroup;
static WLGroup groups[3];
static pthread_mutex_t reportLock=PTHREAD_MUTEX_INITIALIZER;
static void *reportLib;
static int attempted;
static CFMutableDictionaryRef (*channels)(CFStringRef,CFStringRef,uint64_t,uint64_t,uint64_t);
static CFTypeRef (*subscribe)(void*,CFMutableDictionaryRef,CFMutableDictionaryRef*,uint64_t,CFTypeRef);
static Row (*sample)(CFTypeRef,CFMutableDictionaryRef,CFTypeRef);
static Row (*delta)(Row,Row,CFTypeRef);
static CFStringRef (*title)(Row),(*unit)(Row),(*subgroup)(Row),(*stateName)(Row,int);
static int64_t (*energy)(Row,int),(*residence)(Row,int);
static int32_t (*states)(Row);
static double freqs[3][48];
static int lengths[3], superClusters;
int WLDecodeDVFS(const uint32_t *pairs,int count,double *out,int capacity,int skipOff){
    if(!pairs || !out || count<1 || count>64 || capacity<1) return 0;
    int n=0,ended=0;
    for(int j=0;j<count;j++){
        uint32_t f;
        memcpy(&f,(const char*)pairs+j*8,4);
        if(!f){
            if(!j && skipOff)continue;
            ended=1;continue;
        }
        double mhz=f>=100000000 ? f/1e6:f/1e3;
        if(ended || mhz<100 || mhz>10000 || n>=capacity || (n && mhz<=out[n-1]))return 0;
        out[n++]=mhz;
    }
    return n;
}
int WLStateIndex(const char *name,int gpu){
    if(!name || (*name!='P' && *name!='V') || name[1]<'0' || name[1]>'9')return -1;
    char *end=NULL;
    long index=strtol(name+1,&end,10);
    if(index>63 || (*end && !(*name=='V' && *end=='P')))return -1;
    return (int)index - (gpu && *name=='P' ? 1:0);
}
static int table(CFTypeRef data,double *out,int skip){
    if(!data || CFGetTypeID(data)!=CFDataGetTypeID())return 0;
    CFIndex size=CFDataGetLength(data);
    if(size<=0 || size>512 || size%8)return 0;
    return WLDecodeDVFS((const uint32_t *)CFDataGetBytePtr(data),(int)size/8,out,48,skip);
}
static void frequencyTables(io_registry_entry_t pm){
    CFMutableDictionaryRef props=NULL;
    if(IORegistryEntryCreateCFProperties(pm,&props,NULL,0)!=KERN_SUCCESS || !props)return;
    int n=(int)CFDictionaryGetCount(props);
    const void **keys=calloc(n,sizeof(void*)),**values=calloc(n,sizeof(void*));
    if(keys && values){
        CFDictionaryGetKeysAndValues(props,keys,values);
        // M1-M4 commonly publish 1 and 5. Enumerate, collapse duplicate
        // cluster tables and keep their state indexes intact on later chips.
        double low=1e9,high=0;
        for(int i=0;i<n;i++){
            char name[96]={};
            if(CFGetTypeID(keys[i])!=CFStringGetTypeID() ||
                !CFStringGetCString(keys[i],name,sizeof(name),kCFStringEncodingUTF8))continue;
            int number=-1,used=0;
            if(sscanf(name,"voltage-states%d-sram%n",&number,&used)!=1 || used==0 || name[used] || number<0)continue;
            double data[48]={0};
            int len=table(values[i],data,0);
            if(len<2 || data[len-1]<2000)continue;
            double peak=data[len-1];
            if(peak<low){low=peak;lengths[0]=len;memcpy(freqs[0],data,sizeof(data));}
            if(peak>high){high=peak;lengths[1]=len;memcpy(freqs[1],data,sizeof(data));}
        }
        if(high==low)lengths[0]=0;
        lengths[2]=table(CFDictionaryGetValue(props,CFSTR("voltage-states9")),freqs[2],1);
    }
    free(keys);free(values);CFRelease(props);
    io_registry_entry_t gpu=IORegistryEntryFromPath(kIOMainPortDefault,"IODeviceTree:/arm-io/sgx");
    if(gpu){
        CFTypeRef states=IORegistryEntryCreateCFProperty(gpu,CFSTR("perf-states"),NULL,0);
        double speeds[48]={0};
        int count=table(states,speeds,1);
        if(count>0){lengths[2]=count;memcpy(freqs[2],speeds,sizeof(speeds));}
        if(states)CFRelease(states);
        IOObjectRelease(gpu);
    }
}
static void prepare(void){
    if(attempted) return;
    attempted=1;
    reportLib=dlopen("/usr/lib/libIOReport.dylib",RTLD_LOCAL|RTLD_LAZY);
    if(!reportLib) return;
    #define BIND(var,name) if(!(var=dlsym(reportLib,"IOReport" #name))) return
    BIND(channels,CopyChannelsInGroup);BIND(subscribe,CreateSubscription);
    BIND(sample,CreateSamples);BIND(delta,CreateSamplesDelta);
    BIND(title,ChannelGetChannelName);BIND(unit,ChannelGetUnitLabel);BIND(subgroup,ChannelGetSubGroup);
    BIND(energy,SimpleGetIntegerValue);BIND(states,StateGetCount);
    BIND(residence,StateGetResidency);BIND(stateName,StateGetNameForIndex);
    #undef BIND
    CFStringRef names[]={CFSTR("Energy Model"),CFSTR("CPU Stats"),CFSTR("GPU Stats")};
    for(int i=0;i<3;i++){
        WLGroup *g=groups+i;
        g->selected=channels(names[i],i==1 ? CFSTR("CPU Core Performance States"):i==2 ? CFSTR("GPU Performance States"):NULL,0,0,0);
        if(g->selected) g->sub=subscribe(NULL,g->selected,&g->subscribed,0,NULL);
    }
    io_registry_entry_t pm=IORegistryEntryFromPath(kIOMainPortDefault,"IODeviceTree:/arm-io/pmgr");
    if(!pm) return;
    frequencyTables(pm);
    IOObjectRelease(pm);
}
void WLStopReports(void){
    pthread_mutex_lock(&reportLock);
    for(int i=0;i<3;i++){
        WLGroup *g=groups+i;
        if(g->last) CFRelease(g->last);
        if(g->sub) CFRelease(g->sub);
        if(g->subscribed) CFRelease(g->subscribed);
        if(g->selected) CFRelease(g->selected);
        *g=(WLGroup){0}; lengths[i]=0;
    }
    if(reportLib)dlclose(reportLib);
    reportLib=NULL;attempted=0;superClusters=0;
    pthread_mutex_unlock(&reportLock);
}
static void report(WLHost *o,double dt) {
    prepare();
    double times[3]={},weighted[3]={};int unmapped[3]={};
    for(int i=0;i<3;i++){
        WLGroup *g=groups+i;
        if(!g->sub)continue;
        Row current=sample(g->sub,g->subscribed ? g->subscribed:g->selected,NULL);
        Row diff=(current&&g->last&&dt>=0.2&&dt<=8) ? delta(g->last,current,NULL):NULL;
        if(g->last) CFRelease(g->last);
        g->last=current;
        if(!diff)continue;
        CFArrayRef rows=CFDictionaryGetValue(diff,CFSTR("IOReportChannels"));
        if(i==1 && rows && CFGetTypeID(rows)==CFArrayGetTypeID()){
            for(CFIndex j=0;j<CFArrayGetCount(rows);j++){
                CFStringRef label=title(CFArrayGetValueAtIndex(rows,j));
                if(label && CFStringHasPrefix(label,CFSTR("SCPU")))superClusters=1;
            }
        }
        if(rows && CFGetTypeID(rows)==CFArrayGetTypeID()) for(CFIndex j=0;j<CFArrayGetCount(rows);j++){
            Row r=CFArrayGetValueAtIndex(rows,j);
            CFStringRef name=title(r);
            if(!name)continue;
            if(!i){
                double *dest=NULL;
                if(CFEqual(name,CFSTR("CPU Energy"))) dest=&o->wattsCPU;
                else if(CFEqual(name,CFSTR("GPU Energy"))) dest=&o->wattsGPU;
                else if(CFStringHasPrefix(name,CFSTR("DRAM"))) dest=&o->wattsRAM;
                else if(CFStringHasPrefix(name,CFSTR("ANE"))) dest=&o->wattsANE;
                if(!dest)continue;
                CFStringRef u=unit(r);
                if(!u)continue;
                double scale=CFEqual(u,CFSTR("nJ"))?1e9:CFEqual(u,CFSTR("mJ"))?1e3:CFEqual(u,CFSTR("uJ"))?1e6:0;
                if(!scale)continue;
                double power=energy(r,0)/scale/dt;
                if(power>0 && power<200)*dest+=power;
            } else {
                CFStringRef group=subgroup(r);
                if(!group || !CFEqual(group,i==2 ? CFSTR("GPU Performance States"):CFSTR("CPU Core Performance States")))continue;
                int cluster=i==2 ? (CFEqual(name,CFSTR("GPUPH")) ? 2:-1) :
                    CFStringHasPrefix(name,CFSTR("SCPU")) ? 1 :
                    CFStringHasPrefix(name,CFSTR("PCPU")) ? (superClusters?0:1) :
                    CFStringHasPrefix(name,CFSTR("ECPU")) ? 0:-1;
                if(cluster<0 || !lengths[cluster])continue;
                int n=states(r);
                for(int k=0;k<n && k<50;k++){
                    CFStringRef label=stateName(r,k); char text[40]={};
                    if(!label || !CFStringGetCString(label,text,sizeof(text),kCFStringEncodingUTF8)) continue;
                    int index=WLStateIndex(text,i==2);
                    int64_t t=residence(r,k);
                    if(index<0)continue;
                    if(index>=lengths[cluster]){if(t>0)unmapped[cluster]=1;continue;}
                    if(t>0){times[cluster]+=t;weighted[cluster]+=t*freqs[cluster][index];}
                }
            }
        }
        CFRelease(diff);
    }
    if(times[2] && !unmapped[2])o->gpuMHz=weighted[2]/times[2];
    if(times[1] && !unmapped[1])o->perfMHz=weighted[1]/times[1];
    if(times[0] && !unmapped[0])o->effMHz=weighted[0]/times[0];
    if(lengths[1])o->maxMHz=freqs[1][lengths[1]-1];
}
void WLReadHost(WLHost *o,double seconds){
    *o=(WLHost){0};
    host_cpu_load_info_data_t cpu={};
    mach_msg_type_number_t n=HOST_CPU_LOAD_INFO_COUNT;
    mach_port_t host=mach_host_self();
    if(host_statistics(host,HOST_CPU_LOAD_INFO,(host_info_t)&cpu,&n)==KERN_SUCCESS){
        o->busy=(uint64_t)cpu.cpu_ticks[CPU_STATE_USER]+cpu.cpu_ticks[CPU_STATE_NICE]+cpu.cpu_ticks[CPU_STATE_SYSTEM];
        o->idle=cpu.cpu_ticks[CPU_STATE_IDLE];
    }
    vm_statistics64_data_t vm={};n=HOST_VM_INFO64_COUNT;
    if(host_statistics64(host,HOST_VM_INFO64,(host_info64_t)&vm,&n)==KERN_SUCCESS){
        uint64_t page=vm_kernel_page_size;
        o->wired=vm.wire_count*page; o->compressed=vm.compressor_page_count*page;
        o->mem=o->wired+o->compressed+page*(vm.internal_page_count>vm.purgeable_count?vm.internal_page_count-vm.purgeable_count:0);
        o->swapOut=vm.swapouts*page;
    }
    mach_port_deallocate(mach_task_self(),host);
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);o->tickNS=(double)info.numer/info.denom;
    size_t len=sizeof(o->total);
    sysctlbyname("hw.memsize",&o->total,&len,NULL,0);
    len=sizeof(o->pressure);sysctlbyname("kern.memorystatus_vm_pressure_level",&o->pressure,&len,NULL,0);
    struct xsw_usage sw={};len=sizeof(sw);
    if(!sysctlbyname("vm.swapusage",&sw,&len,NULL,0)){o->swapUsed=sw.xsu_used;o->swapTotal=sw.xsu_total;}
    network(o);pthread_mutex_lock(&reportLock);report(o,seconds);pthread_mutex_unlock(&reportLock);
}
