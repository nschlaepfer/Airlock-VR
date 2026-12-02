#include "klvr_fire_identity.h"
#include <cstring>
#include <type_traits>

namespace klvr { namespace {
// SHA-256 for diagnostic content identity, with no platform library dependency.
// Byte encoding below is explicit; no struct padding or host endian enters a hash.
class Sha256 {
    uint32_t h[8]={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
                   0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    uint8_t block[64]{};
    size_t used=0;
    uint64_t length=0;
    static uint32_t rotate(uint32_t x,unsigned n) {return (x>>n)|(x<<(32-n));}
    void compress() {
        static constexpr uint32_t k[64]={
            0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
            0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
            0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
            0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
            0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
            0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
            0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
            0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
        uint32_t w[64];
        for(unsigned i=0;i<16;i++)w[i]=(uint32_t(block[4*i])<<24)|(uint32_t(block[4*i+1])<<16)
                                      |(uint32_t(block[4*i+2])<<8)|block[4*i+3];
        for(unsigned i=16;i<64;i++) {
            uint32_t a=w[i-15],b=w[i-2];
            w[i]=w[i-16]+(rotate(a,7)^rotate(a,18)^(a>>3))+w[i-7]+(rotate(b,17)^rotate(b,19)^(b>>10));
        }
        uint32_t a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],v=h[7];
        for(unsigned i=0;i<64;i++) {
            uint32_t t1=v+(rotate(e,6)^rotate(e,11)^rotate(e,25))+((e&f)^(~e&g))+k[i]+w[i];
            uint32_t t2=(rotate(a,2)^rotate(a,13)^rotate(a,22))+((a&b)^(a&c)^(b&c));
            v=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2;
        }
        h[0]+=a;h[1]+=b;h[2]+=c;h[3]+=d;h[4]+=e;h[5]+=f;h[6]+=g;h[7]+=v;
    }
public:
    void update(const void *data,size_t n) {
        const auto *p=static_cast<const uint8_t*>(data);length+=n;
        while(n) {
            size_t take=64-used;if(take>n)take=n;
            std::memcpy(block+used,p,take);used+=take;p+=take;n-=take;
            if(used==64){compress();used=0;}
        }
    }
    void u32(uint32_t n) {
        uint8_t le[4]={uint8_t(n),uint8_t(n>>8),uint8_t(n>>16),uint8_t(n>>24)};
        update(le,sizeof le);
    }
    void finish(uint8_t out[32]) {
        const uint64_t bits=length*8;const uint8_t one=0x80,zero=0;
        update(&one,1);while(used!=56)update(&zero,1);
        uint8_t be[8];for(unsigned i=0;i<8;i++)be[7-i]=uint8_t(bits>>(i*8));update(be,8);
        for(unsigned i=0;i<8;i++)for(unsigned j=0;j<4;j++)out[4*i+j]=uint8_t(h[i]>>(24-8*j));
    }
};
}

static_assert(sizeof(klvr_fire_runtime_identity)==144,"versioned identity ABI");
static_assert(std::is_trivially_copyable<FireIdentityRoutes>::value,"bounded POD declaration");

void fire_identity_hash(const void *data,size_t bytes,uint8_t out[32]) {
    Sha256 hash;hash.update(data,bytes);hash.finish(out);
}

void fire_identity_finish(klvr_fire_runtime_identity &out,const std::string &manifest,
                          const std::string &binding,const FireIdentityRoutes &r) {
    out.schema=KLVR_FIRE_IDENTITY_SCHEMA;out.bytes=sizeof out;
    out.manifest_bytes=manifest.size();out.binding_bytes=binding.size();
    fire_identity_hash(manifest.data(),manifest.size(),out.manifest_sha256);
    out.flags|=KLVR_FIRE_IDENTITY_MANIFEST_HASH;
    if(out.selection_kind!=KLVR_FIRE_IDENTITY_SELECTION_NONE) {
        fire_identity_hash(binding.data(),binding.size(),out.binding_sha256);
        out.flags|=KLVR_FIRE_IDENTITY_BINDING_HASH;
    }else out.flags|=KLVR_FIRE_IDENTITY_BINDING_NONE;
    out.flags|=r.flags;
    if(r.count>KLVR_FIRE_IDENTITY_ROUTES || r.count!=r.total || r.set_name_bytes>KLVR_FIRE_IDENTITY_SET_NAME)
        out.flags|=KLVR_FIRE_IDENTITY_ROUTES_UNAVAILABLE;
    const uint32_t route_errors=KLVR_FIRE_IDENTITY_ROUTES_TRUNCATED|KLVR_FIRE_IDENTITY_SET_NAME_TRUNCATED
                               |KLVR_FIRE_IDENTITY_ROUTES_UNAVAILABLE;
    if(!(out.flags&route_errors)) {
        Sha256 hash;static constexpr char domain[]="klepton-native-fire-routes-v1";
        hash.update(domain,sizeof domain); // including the domain's NUL
        hash.u32(r.present);hash.u32(r.type);hash.u32(r.set_plus_one);
        hash.u32(r.supports_dominant);hash.u32(r.hands_only);
        hash.u32(r.set_name_bytes);hash.update(r.set_name,r.set_name_bytes);
        hash.u32(r.total);
        for(uint32_t i=0;i<r.count;i++) {
            const auto &b=r.routes[i];
            hash.u32(b.logical_hand);hash.u32(b.component);hash.u32(b.sub);hash.u32(b.dpad_click);
            hash.u32(b.fixed_hand);hash.u32(b.constant_bits);hash.u32(b.on_bits);hash.u32(b.off_bits);
        }
        hash.finish(out.static_fire_routes_sha256);out.flags|=KLVR_FIRE_IDENTITY_ROUTES_HASH;
    }
    out.status=(out.flags&(route_errors|KLVR_FIRE_IDENTITY_READ_ERROR))
        ?KLVR_FIRE_IDENTITY_INCOMPLETE:KLVR_FIRE_IDENTITY_READY;
    if(out.generation==UINT64_MAX)out.status=KLVR_FIRE_IDENTITY_EXHAUSTED;
}
}
