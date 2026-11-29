# iPhone receiver test — 29 November 2026

Physical test showed 930 queued/decoded packets, 417 aggregate drops and nine underruns with DUALMIKE as the audio output. Previous counters did not distinguish decoding, engine and queue failures. Therefore a root cause is not proven by these figures.

The old playback loop reset the whole AVAudioPlayerNode queue on overflow and counted completions at dataPlayedBack, which can include downstream output latency. The revised implementation counts dataRendered completions for node queue occupancy, uses a 120 ms startup prebuffer and a 600 ms queue ceiling, and drops new overflow packets without flushing all scheduled audio. These are initial tuning choices, not measured optimums. New counters identify decoder errors, queue drops, engine drops, codec, decoded packet duration and scheduled queue milliseconds. A new test on both phone speaker and DUALMIKE output is required.

Midland firmware 1.1.5 / HW 2.0: CBTalk reads device information, but RCForb still receives registration status 07 after 252 characteristic reads. No physical PTT event is confirmed. The GAIA notification request remains unsupported on the observed connection. No changes to registration bytes or TX safeguards in this audio revision.
