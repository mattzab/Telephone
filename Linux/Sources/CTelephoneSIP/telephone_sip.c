//
//  telephone_sip.c
//  Telephone
//
//  Linux port of the PJSIP glue that lives in AKSIPUserAgent.m, AKSIPAccount.m
//  and AKSIPCall.m on macOS.
//
//  Copyright © 2008-2016 Alexey Kuznetsov
//  Copyright © 2016-2022 64 Characters
//
//  Telephone is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  Telephone is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//

#include "telephone_sip.h"

#include <pjsua-lib/pjsua.h>
#include <stdio.h>
#include <string.h>

#define THIS_FILE "telephone_sip.c"

#define RINGBACK_FREQ1      440
#define RINGBACK_FREQ2      480
#define RINGBACK_ON         2000
#define RINGBACK_OFF        4000
#define RING_FREQ1          800
#define RING_FREQ2          640
#define RING_ON             200
#define RING_OFF            100
#define RING_CNT            3
#define RING_INTERVAL       3000

static struct {
    int started;
    tsip_callbacks callbacks;
    pj_pool_t *pool;
    pjsua_transport_id udp;
    pjsua_transport_id tcp;
    pjsua_transport_id tls;
    int play_tones;
    pjsua_conf_port_id ringback_slot;
    pjmedia_port *ringback_port;
    int ringback_count;
    pjsua_conf_port_id ring_slot;
    pjmedia_port *ring_port;
    int ring_count;
    pj_bool_t ringback_on[PJSUA_MAX_CALLS];
    pj_bool_t ring_on[PJSUA_MAX_CALLS];
    pj_bool_t muted[PJSUA_MAX_CALLS];
} app = {
    .udp = PJSUA_INVALID_ID,
    .tcp = PJSUA_INVALID_ID,
    .tls = PJSUA_INVALID_ID,
    .ringback_slot = PJSUA_INVALID_ID,
    .ring_slot = PJSUA_INVALID_ID,
};

static int is_empty(const char *s);

// MARK: - Logging
//
// pjsua's own log file goes through buffered stdio, so nothing reached telephone.log until about 4 KB had
// piled up (and it was lost on a crash), and console output sat in stdout's buffer when stdout is not a
// terminal. Write the log ourselves, a line at a time.

static FILE *log_fp;
static unsigned log_file_level;
static unsigned log_console_level;

static void log_writer(int level, const char *data, int len) {
    if (len <= 0) return;
    if (log_fp && level <= (int)log_file_level) {
        fwrite(data, 1, (size_t)len, log_fp);
        if (data[len - 1] != '\n') fputc('\n', log_fp);
        fflush(log_fp);
    }
    if (level <= (int)log_console_level) {
        fwrite(data, 1, (size_t)len, stderr);
        if (data[len - 1] != '\n') fputc('\n', stderr);
    }
}

static void open_log_file(const char *path) {
    if (log_fp) { fclose(log_fp); log_fp = NULL; }
    if (is_empty(path)) return;
    char previous[1024];
    snprintf(previous, sizeof(previous), "%s.1", path);
    rename(path, previous);  // keep the previous run's log next to the new one
    log_fp = fopen(path, "w");
}

void tsip_log(int level, const char *message) {
    if (!message) return;
    char line[1200];
    int len = snprintf(line, sizeof(line), "telephone      %s\n", message);
    if (len > (int)sizeof(line) - 1) len = (int)sizeof(line) - 1;
    log_writer(level, line, len);
}

static void ensure_thread_registered(void) {
    static __thread pj_thread_desc desc;
    if (!pj_thread_is_registered()) {
        pj_thread_t *thread = NULL;
        pj_bzero(desc, sizeof(desc));
        pj_thread_register("tsip", desc, &thread);
    }
}

static pj_str_t str(const char *s) {
    return pj_str((char *)(s ? s : ""));
}

static int is_empty(const char *s) {
    return s == NULL || s[0] == '\0';
}

static void copy_pj_str(char *dst, size_t size, const pj_str_t *src) {
    size_t n = (size_t)src->slen < size - 1 ? (size_t)src->slen : size - 1;
    if (n > 0) memcpy(dst, src->ptr, n);
    dst[n] = '\0';
}

static int valid_call(int call_id) {
    return call_id >= 0 && call_id < PJSUA_MAX_CALLS;
}

// MARK: - Tones

static void ringback_start(int call_id) {
    if (!app.play_tones || app.ringback_slot == PJSUA_INVALID_ID || app.ringback_on[call_id]) return;
    app.ringback_on[call_id] = PJ_TRUE;
    if (++app.ringback_count == 1) {
        pjsua_conf_connect(app.ringback_slot, 0);
    }
}

static void ring_stop(int call_id) {
    if (app.ringback_on[call_id]) {
        app.ringback_on[call_id] = PJ_FALSE;
        if (--app.ringback_count == 0 && app.ringback_slot != PJSUA_INVALID_ID) {
            pjsua_conf_disconnect(app.ringback_slot, 0);
            pjmedia_tonegen_rewind(app.ringback_port);
        }
    }
    if (app.ring_on[call_id]) {
        app.ring_on[call_id] = PJ_FALSE;
        if (--app.ring_count == 0 && app.ring_slot != PJSUA_INVALID_ID) {
            pjsua_conf_disconnect(app.ring_slot, 0);
            pjmedia_tonegen_rewind(app.ring_port);
        }
    }
}

static void ring_start(int call_id) {
    if (!app.play_tones || app.ring_slot == PJSUA_INVALID_ID || app.ring_on[call_id]) return;
    app.ring_on[call_id] = PJ_TRUE;
    if (++app.ring_count == 1) {
        pjsua_conf_connect(app.ring_slot, 0);
    }
}

static pj_status_t create_tone(const char *name, unsigned freq1, unsigned freq2, unsigned on, unsigned off,
                               unsigned count, unsigned interval, pjmedia_port **port, pjsua_conf_port_id *slot) {
    pjsua_media_config media;
    pjsua_media_config_default(&media);
    unsigned samples_per_frame = media.audio_frame_ptime * media.clock_rate * media.channel_count / 1000;
    pj_str_t pjname = pj_str((char *)name);
    pj_status_t status = pjmedia_tonegen_create2(app.pool, &pjname, media.clock_rate, media.channel_count,
                                                 samples_per_frame, 16, PJMEDIA_TONEGEN_LOOP, port);
    if (status != PJ_SUCCESS) return status;
    pjmedia_tone_desc tones[RING_CNT];
    pj_bzero(tones, sizeof(tones));
    for (unsigned i = 0; i < count; i++) {
        tones[i].freq1 = (short)freq1;
        tones[i].freq2 = (short)freq2;
        tones[i].on_msec = (short)on;
        tones[i].off_msec = (short)off;
    }
    tones[count - 1].off_msec = (short)interval;
    pjmedia_tonegen_play(*port, count, tones, PJMEDIA_TONEGEN_LOOP);
    return pjsua_conf_add_port(app.pool, *port, slot);
}

// MARK: - Callbacks

static void on_reg_state2(pjsua_acc_id acc_id, pjsua_reg_info *info) {
    (void)info;
    pjsua_acc_info ai;
    if (pjsua_acc_get_info(acc_id, &ai) != PJ_SUCCESS) return;
    char reason[128];
    copy_pj_str(reason, sizeof(reason), &ai.status_text);
    if (app.callbacks.on_registration_state) {
        app.callbacks.on_registration_state(app.callbacks.context, acc_id, ai.status, reason, ai.expires);
    }
}

static void on_incoming_call(pjsua_acc_id acc_id, pjsua_call_id call_id, pjsip_rx_data *rdata) {
    (void)rdata;
    pjsua_call_info ci;
    if (pjsua_call_get_info(call_id, &ci) != PJ_SUCCESS) return;
    char remote[512];
    copy_pj_str(remote, sizeof(remote), &ci.remote_info);
    if (valid_call(call_id)) app.muted[call_id] = PJ_FALSE;
    // 180 Ringing, the application answers or hangs up later.
    pjsua_call_answer(call_id, 180, NULL, NULL);
    if (valid_call(call_id)) ring_start(call_id);
    if (app.callbacks.on_incoming_call) {
        app.callbacks.on_incoming_call(app.callbacks.context, acc_id, call_id, remote);
    }
}

static void on_call_state(pjsua_call_id call_id, pjsip_event *e) {
    (void)e;
    pjsua_call_info ci;
    if (pjsua_call_get_info(call_id, &ci) != PJ_SUCCESS) return;
    if (valid_call(call_id)) {
        if (ci.state == PJSIP_INV_STATE_DISCONNECTED || ci.state == PJSIP_INV_STATE_CONFIRMED ||
            ci.state == PJSIP_INV_STATE_CONNECTING) {
            ring_stop(call_id);
        } else if (ci.state == PJSIP_INV_STATE_EARLY && ci.role == PJSIP_ROLE_UAC &&
                   ci.last_status == PJSIP_SC_RINGING && ci.media_status == PJSUA_CALL_MEDIA_NONE) {
            ringback_start(call_id);
        }
        if (ci.state == PJSIP_INV_STATE_DISCONNECTED) app.muted[call_id] = PJ_FALSE;
    }
    char text[128];
    copy_pj_str(text, sizeof(text), &ci.last_status_text);
    if (app.callbacks.on_call_state) {
        app.callbacks.on_call_state(app.callbacks.context, call_id, ci.state, ci.last_status, text);
    }
}

static void on_call_media_state(pjsua_call_id call_id) {
    pjsua_call_info ci;
    if (pjsua_call_get_info(call_id, &ci) != PJ_SUCCESS) return;
    if (ci.media_status == PJSUA_CALL_MEDIA_ACTIVE || ci.media_status == PJSUA_CALL_MEDIA_REMOTE_HOLD) {
        if (valid_call(call_id)) ring_stop(call_id);
        pjsua_conf_port_id slot = pjsua_call_get_conf_port(call_id);
        if (slot != PJSUA_INVALID_ID) {
            pjsua_conf_connect(slot, 0);
            if (!(valid_call(call_id) && app.muted[call_id])) pjsua_conf_connect(0, slot);
        }
    }
    if (app.callbacks.on_call_media_state) {
        app.callbacks.on_call_media_state(app.callbacks.context, call_id, ci.media_status);
    }
}

// MARK: - Lifecycle

void tsip_config_default(tsip_config *config) {
    memset(config, 0, sizeof(*config));
    config->max_calls = 4;
    config->log_level = 3;
    config->console_log_level = 0;
    config->play_tones = 1;
    config->enable_tcp_tls = 1;
}

void tsip_account_config_default(tsip_account_config *config) {
    memset(config, 0, sizeof(*config));
    config->transport = TSIP_TRANSPORT_UDP;
    config->register_with_registrar = 1;
}

void tsip_error_string(int status, char *buffer, size_t size) {
    pj_str_t s = pj_strerror((pj_status_t)status, buffer, (pj_size_t)size);
    if ((size_t)s.slen < size) buffer[s.slen] = '\0';
}

static pj_status_t create_transport(pjsip_transport_type_e type, pjsua_transport_config *cfg,
                                    pjsua_transport_id *id) {
    pj_status_t status = pjsua_transport_create(type, cfg, id);
    if (status != PJ_SUCCESS && cfg->port != 0) {
        unsigned port = cfg->port;
        cfg->port = 0;
        status = pjsua_transport_create(type, cfg, id);
        cfg->port = port;
    }
    return status;
}

int tsip_start(const tsip_config *config, const tsip_callbacks *callbacks) {
    if (app.started) return TSIP_SUCCESS;

    pj_log_set_level(0);  // quiet until pjsua_init installs log_writer
    pj_status_t status = pjsua_create();
    if (status != PJ_SUCCESS) return status;
    ensure_thread_registered();

    app.callbacks = *callbacks;
    app.play_tones = config->play_tones;
    app.pool = pjsua_pool_create("tsip", 4000, 1000);

    pjsua_config cfg;
    pjsua_logging_config log_cfg;
    pjsua_media_config media_cfg;
    pjsua_transport_config transport_cfg;
    pjsua_config_default(&cfg);
    pjsua_logging_config_default(&log_cfg);
    pjsua_media_config_default(&media_cfg);
    pjsua_transport_config_default(&transport_cfg);

    cfg.max_calls = config->max_calls > 0 ? config->max_calls : 4;
    cfg.use_timer = PJSUA_SIP_TIMER_INACTIVE;
    if (!is_empty(config->outbound_proxy)) {
        cfg.outbound_proxy_cnt = 1;
        cfg.outbound_proxy[0] = str(config->outbound_proxy);
    }
    if (!is_empty(config->stun_server)) {
        cfg.stun_srv_cnt = 1;
        cfg.stun_srv[0] = str(config->stun_server);
    }
    cfg.stun_try_ipv6 = PJ_TRUE;
    cfg.user_agent = str(is_empty(config->user_agent) ? "Telephone (Linux)" : config->user_agent);
    cfg.cb.on_incoming_call = &on_incoming_call;
    cfg.cb.on_call_state = &on_call_state;
    cfg.cb.on_call_media_state = &on_call_media_state;
    cfg.cb.on_reg_state2 = &on_reg_state2;

    log_file_level = config->log_level;
    log_console_level = config->console_log_level;
    open_log_file(config->log_file);
    log_cfg.level = log_file_level > log_console_level ? log_file_level : log_console_level;
    log_cfg.console_level = log_cfg.level;  // every line goes to log_writer, which sorts file from console
    log_cfg.cb = &log_writer;

    media_cfg.no_vad = !config->detect_voice_activity;
    media_cfg.enable_ice = config->use_ice ? PJ_TRUE : PJ_FALSE;
    media_cfg.snd_auto_close_time = 1;
    media_cfg.ec_options = PJMEDIA_ECHO_USE_SW_ECHO;

    status = pjsua_init(&cfg, &log_cfg, &media_cfg);
    if (status != PJ_SUCCESS) goto fail;

    if (config->play_tones) {
        if (create_tone("ringback", RINGBACK_FREQ1, RINGBACK_FREQ2, RINGBACK_ON, RINGBACK_OFF, 1, RINGBACK_OFF,
                        &app.ringback_port, &app.ringback_slot) != PJ_SUCCESS) {
            app.ringback_slot = PJSUA_INVALID_ID;
        }
        if (create_tone("ring", RING_FREQ1, RING_FREQ2, RING_ON, RING_OFF, RING_CNT, RING_INTERVAL,
                        &app.ring_port, &app.ring_slot) != PJ_SUCCESS) {
            app.ring_slot = PJSUA_INVALID_ID;
        }
    }

    transport_cfg.port = config->port > 0 ? config->port : 5060;
    if (config->loopback_only) {
        transport_cfg.bound_addr = pj_str("127.0.0.1");
        transport_cfg.public_addr = pj_str("127.0.0.1");
    }
    status = create_transport(PJSIP_TRANSPORT_UDP, &transport_cfg, &app.udp);
    if (status != PJ_SUCCESS) goto fail;
    if (transport_cfg.port != 0) {
        pjsua_transport_info info;
        if (pjsua_transport_get_info(app.udp, &info) == PJ_SUCCESS) {
            transport_cfg.port = pj_sockaddr_get_port(&info.local_addr);
        }
    }
    if (config->enable_tcp_tls) {
        if (create_transport(PJSIP_TRANSPORT_TCP, &transport_cfg, &app.tcp) != PJ_SUCCESS) {
            app.tcp = PJSUA_INVALID_ID;
        }
        transport_cfg.port = transport_cfg.port > 0 ? transport_cfg.port + 1 : 0;
        if (create_transport(PJSIP_TRANSPORT_TLS, &transport_cfg, &app.tls) != PJ_SUCCESS) {
            app.tls = PJSUA_INVALID_ID;
        }
    }

    status = pjsua_start();
    if (status != PJ_SUCCESS) goto fail;

    if (config->null_audio || pjmedia_aud_dev_count() == 0) {
        pjsua_set_null_snd_dev();
    }

    app.started = 1;
    return TSIP_SUCCESS;

fail:
    pjsua_destroy();
    app.pool = NULL;
    app.udp = app.tcp = app.tls = PJSUA_INVALID_ID;
    app.ring_slot = app.ringback_slot = PJSUA_INVALID_ID;
    return status;
}

void tsip_stop(void) {
    if (!app.started) return;
    ensure_thread_registered();
    pjsua_call_hangup_all();
    if (app.ringback_slot != PJSUA_INVALID_ID) pjsua_conf_remove_port(app.ringback_slot);
    if (app.ring_slot != PJSUA_INVALID_ID) pjsua_conf_remove_port(app.ring_slot);
    if (app.ringback_port) pjmedia_port_destroy(app.ringback_port);
    if (app.ring_port) pjmedia_port_destroy(app.ring_port);
    if (app.pool) pj_pool_release(app.pool);
    pjsua_destroy();
    memset(&app, 0, sizeof(app));
    if (log_fp) { fclose(log_fp); log_fp = NULL; }
    app.udp = app.tcp = app.tls = PJSUA_INVALID_ID;
    app.ring_slot = app.ringback_slot = PJSUA_INVALID_ID;
}

int tsip_is_started(void) {
    return app.started;
}

unsigned tsip_local_port(void) {
    if (!app.started || app.udp == PJSUA_INVALID_ID) return 0;
    ensure_thread_registered();
    pjsua_transport_info info;
    if (pjsua_transport_get_info(app.udp, &info) != PJ_SUCCESS) return 0;
    return pj_sockaddr_get_port(&info.local_addr);
}

// MARK: - Accounts

int tsip_account_add(const tsip_account_config *config, int *account_id) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();

    char id[512], reg_uri[512], proxy[512];
    const char *transport_param = "";
    pjsua_transport_id transport = app.udp;
    switch (config->transport) {
        case TSIP_TRANSPORT_TCP:
            transport_param = ";transport=tcp";
            transport = app.tcp;
            break;
        case TSIP_TRANSPORT_TLS:
            transport_param = ";transport=tls";
            transport = app.tls;
            break;
        default:
            break;
    }
    if (transport == PJSUA_INVALID_ID) return PJ_EINVALIDOP;

    if (!is_empty(config->display_name)) {
        snprintf(id, sizeof(id), "\"%s\" <sip:%s@%s>", config->display_name, config->user, config->domain);
    } else {
        snprintf(id, sizeof(id), "<sip:%s@%s>", config->user, config->domain);
    }
    snprintf(reg_uri, sizeof(reg_uri), "sip:%s%s",
             is_empty(config->registrar) ? config->domain : config->registrar, transport_param);

    pjsua_acc_config cfg;
    pjsua_acc_config_default(&cfg);
    cfg.id = str(id);
    if (config->register_with_registrar) cfg.reg_uri = str(reg_uri);
    cfg.cred_count = 1;
    cfg.cred_info[0].realm = str(is_empty(config->realm) ? "*" : config->realm);
    cfg.cred_info[0].scheme = pj_str("digest");
    cfg.cred_info[0].username = str(is_empty(config->username) ? config->user : config->username);
    cfg.cred_info[0].data_type = PJSIP_CRED_DATA_PLAIN_PASSWD;
    cfg.cred_info[0].data = str(config->password);
    cfg.rtp_cfg.port = 4000;
    // Without an explicit proxy, route requests through a separately configured registrar, so that accounts whose
    // SIP domain does not resolve (or has no SRV records) can still place calls.
    const char *route = !is_empty(config->proxy) ? config->proxy
                        : (config->register_with_registrar ? config->registrar : NULL);
    if (!is_empty(route)) {
        snprintf(proxy, sizeof(proxy), "sip:%s%s;lr", route, transport_param);
        cfg.proxy_cnt = 1;
        cfg.proxy[0] = str(proxy);
    }
    if (config->reregistration_time > 0) cfg.reg_timeout = config->reregistration_time;
    cfg.transport_id = transport;
    cfg.use_srtp = config->transport == TSIP_TRANSPORT_TLS ? PJMEDIA_SRTP_MANDATORY : PJMEDIA_SRTP_DISABLED;
    cfg.allow_contact_rewrite = PJ_TRUE;
    cfg.allow_via_rewrite = PJ_TRUE;
    // Behind NAT, advertise the public address the registrar saw (from the REGISTER response's Via) in SDP when
    // STUN isn't configured. Otherwise a PBX that doesn't do symmetric RTP (Asterisk chan_sip nat=no, the default
    // on many FreePBX extensions) sends our audio to a private LAN address and the call has no sound.
    cfg.allow_sdp_nat_rewrite = PJ_TRUE;

    pjsua_acc_id acc = PJSUA_INVALID_ID;
    pj_status_t status = pjsua_acc_add(&cfg, PJ_FALSE, &acc);
    if (status == PJ_SUCCESS && account_id) *account_id = acc;
    return status;
}

int tsip_account_add_local(int *account_id) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    pjsua_acc_id acc = PJSUA_INVALID_ID;
    pj_status_t status = pjsua_acc_add_local(app.udp, PJ_FALSE, &acc);
    if (status == PJ_SUCCESS && account_id) *account_id = acc;
    return status;
}

int tsip_account_remove(int account_id) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    return pjsua_acc_del(account_id);
}

int tsip_account_set_registration(int account_id, int renew) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    return pjsua_acc_set_registration(account_id, renew ? PJ_TRUE : PJ_FALSE);
}

int tsip_account_get_info(int account_id, tsip_account_info *info) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    pjsua_acc_info ai;
    pj_status_t status = pjsua_acc_get_info(account_id, &ai);
    if (status != PJ_SUCCESS) return status;
    memset(info, 0, sizeof(*info));
    info->status_code = ai.status;
    info->expires = (int)ai.expires;
    info->is_registered = ai.has_registration && ai.status / 100 == 2 && ai.expires > 0;
    copy_pj_str(info->status_text, sizeof(info->status_text), &ai.status_text);
    return PJ_SUCCESS;
}

// MARK: - Calls

int tsip_call_make(int account_id, const char *destination_uri, int *call_id) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    pj_str_t uri = str(destination_uri);
    pjsua_call_id call = PJSUA_INVALID_ID;
    pj_status_t status = pjsua_call_make_call(account_id, &uri, NULL, NULL, NULL, &call);
    if (status == PJ_SUCCESS) {
        if (valid_call(call)) app.muted[call] = PJ_FALSE;
        if (call_id) *call_id = call;
    }
    return status;
}

int tsip_call_answer(int call_id, unsigned status_code) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    if (valid_call(call_id)) ring_stop(call_id);
    return pjsua_call_answer(call_id, status_code ? status_code : 200, NULL, NULL);
}

int tsip_call_hangup(int call_id) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    if (valid_call(call_id)) ring_stop(call_id);
    return pjsua_call_hangup(call_id, 0, NULL, NULL);
}

void tsip_call_hangup_all(void) {
    if (!app.started) return;
    ensure_thread_registered();
    pjsua_call_hangup_all();
}

int tsip_call_hold(int call_id) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    return pjsua_call_set_hold(call_id, NULL);
}

int tsip_call_unhold(int call_id) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    return pjsua_call_reinvite(call_id, PJSUA_CALL_UNHOLD, NULL);
}

int tsip_call_set_muted(int call_id, int muted) {
    if (!app.started || !valid_call(call_id)) return PJ_EINVALIDOP;
    ensure_thread_registered();
    app.muted[call_id] = muted ? PJ_TRUE : PJ_FALSE;
    pjsua_conf_port_id slot = pjsua_call_get_conf_port(call_id);
    if (slot == PJSUA_INVALID_ID) return PJ_SUCCESS;
    return muted ? pjsua_conf_disconnect(0, slot) : pjsua_conf_connect(0, slot);
}

int tsip_call_send_dtmf(int call_id, const char *digits) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    pj_str_t d = str(digits);
    return pjsua_call_dial_dtmf(call_id, &d);
}

int tsip_call_get_info(int call_id, tsip_call_info *info) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    pjsua_call_info ci;
    pj_status_t status = pjsua_call_get_info(call_id, &ci);
    if (status != PJ_SUCCESS) return status;
    memset(info, 0, sizeof(*info));
    info->state = ci.state;
    info->media_status = ci.media_status;
    info->last_status_code = ci.last_status;
    info->is_incoming = ci.role == PJSIP_ROLE_UAS;
    info->is_muted = valid_call(call_id) ? app.muted[call_id] : 0;
    info->connect_duration = (int)ci.connect_duration.sec;
    copy_pj_str(info->remote_info, sizeof(info->remote_info), &ci.remote_info);
    copy_pj_str(info->remote_contact, sizeof(info->remote_contact), &ci.remote_contact);
    copy_pj_str(info->state_text, sizeof(info->state_text), &ci.state_text);
    copy_pj_str(info->last_status_text, sizeof(info->last_status_text), &ci.last_status_text);
    return PJ_SUCCESS;
}

unsigned tsip_call_count(void) {
    if (!app.started) return 0;
    ensure_thread_registered();
    return pjsua_call_get_count();
}

// MARK: - Audio devices

int tsip_audio_device_refresh(void) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    return pjmedia_aud_dev_refresh();
}

unsigned tsip_audio_device_count(void) {
    if (!app.started) return 0;
    ensure_thread_registered();
    return pjmedia_aud_dev_count();
}

int tsip_audio_device_get(unsigned index, tsip_audio_device *device) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    pjmedia_aud_dev_info info;
    pj_status_t status = pjmedia_aud_dev_get_info((pjmedia_aud_dev_index)index, &info);
    if (status != PJ_SUCCESS) return status;
    memset(device, 0, sizeof(*device));
    device->identifier = (int)index;
    snprintf(device->name, sizeof(device->name), "%s", info.name);
    snprintf(device->driver, sizeof(device->driver), "%s", info.driver);
    device->inputs = info.input_count;
    device->outputs = info.output_count;
    return PJ_SUCCESS;
}

int tsip_audio_set_devices(int capture, int playback) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    return pjsua_set_snd_dev(capture < 0 ? PJMEDIA_AUD_DEFAULT_CAPTURE_DEV : capture,
                             playback < 0 ? PJMEDIA_AUD_DEFAULT_PLAYBACK_DEV : playback);
}

int tsip_audio_set_null_device(void) {
    if (!app.started) return PJ_EINVALIDOP;
    ensure_thread_registered();
    return pjsua_set_null_snd_dev();
}
