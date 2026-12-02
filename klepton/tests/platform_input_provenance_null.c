#include "../runtime/openvr/platform/klvr_platform_null.h"
#include <stdio.h>
#include <string.h>
int main(void){
 unsigned checks=0;
 for(int h=0;h<2;h++){
  klvr_controller *in=&klvr_null.ctl[h];memset(in,0,sizeof *in);
  in->connected=1;in->buttons=KLVR_BTN_OPTICAL_FIRE_MODE|KLVR_BTN_OPTICAL_FIRE;
  in->trigger=.25f;in->grip=.75f;in->optical_source=1;in->optical_interruption=9;
  in->optical_fire_press_sequence=4;in->optical_fire_press_age=.01;
  in->input_provenance.packet_revision=11;in->input_provenance.publication_tag=(klvr_input_operation_tag){123,456,(unsigned)h,1};
  in->input_provenance.source_kind=KLVR_INPUT_SOURCE_OPTICAL;in->input_provenance.sample_flags=KLVR_INPUT_PACKET_SAMPLED;in->input_provenance.attribution_flags=3;
  klvr_controller out;klvr_plat_controller(h,&out);
  if(out.connected!=in->connected || out.buttons!=in->buttons || out.trigger!=in->trigger || out.grip!=in->grip || out.optical_source!=in->optical_source || out.optical_interruption!=9 || out.optical_fire_press_sequence!=4 || out.optical_fire_press_age!=.01)return 1;checks++;
  if(out.input_provenance.source_kind!=KLVR_INPUT_SOURCE_NULL_UNATTRIBUTED || out.input_provenance.sample_flags || out.input_provenance.attribution_flags)return 2;checks++;
  if(out.input_provenance.packet_revision!=11 || out.input_provenance.publication_tag.operation_sequence!=456)return 3;checks++;
 }
 printf("{\"null_checks\":%u,\"failures\":0}\n",checks);return 0;
}
