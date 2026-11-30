//
//  telephone_sip.h
//  Telephone
//
//  A small C facade over pjsua that the Linux port uses in place of the
//  Objective-C AKSIPUserAgent/AKSIPAccount/AKSIPCall wrappers. It hides
//  PJSIP structs, macros and pj_str_t from Swift and reports events through
//  plain C callbacks. Callbacks are invoked on PJSIP worker threads.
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

#ifndef TELEPHONE_SIP_H
#define TELEPHONE_SIP_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TSIP_INVALID_ID (-1)
#define TSIP_SUCCESS 0

typedef enum {
    TSIP_TRANSPORT_UDP = 0,
    TSIP_TRANSPORT_TCP = 1,
    TSIP_TRANSPORT_TLS = 2
} tsip_transport;

/// Mirrors pjsip_inv_state.
typedef enum {
    TSIP_CALL_NULL = 0,
    TSIP_CALL_CALLING = 1,
    TSIP_CALL_INCOMING = 2,
    TSIP_CALL_EARLY = 3,
    TSIP_CALL_CONNECTING = 4,
    TSIP_CALL_CONFIRMED = 5,
    TSIP_CALL_DISCONNECTED = 6
} tsip_call_state;

/// Mirrors pjsua_call_media_status.
typedef enum {
    TSIP_MEDIA_NONE = 0,
    TSIP_MEDIA_ACTIVE = 1,
    TSIP_MEDIA_LOCAL_HOLD = 2,
    TSIP_MEDIA_REMOTE_HOLD = 3,
    TSIP_MEDIA_ERROR = 4
} tsip_media_status;

typedef struct {
    void *context;
    void (*on_registration_state)(void *context, int account_id, int status_code, const char *reason,
                                  int expires);
    void (*on_incoming_call)(void *context, int account_id, int call_id, const char *remote_info);
    void (*on_call_state)(void *context, int call_id, int state, int last_status_code,
                          const char *last_status_text);
    void (*on_call_media_state)(void *context, int call_id, int media_status);
} tsip_callbacks;

typedef struct {
    /// Local SIP port. 0 picks 5060 or the next free port.
    unsigned port;
    unsigned max_calls;
    unsigned log_level;
    unsigned console_log_level;
    const char *log_file;            // nullable
    const char *user_agent;          // nullable
    const char *stun_server;         // nullable, host[:port]
    const char *outbound_proxy;      // nullable, SIP URI
    int use_ice;
    int detect_voice_activity;
    /// Use the null sound device (no audio hardware), e.g. on CI.
    int null_audio;
    /// Bind only to the loopback interface and advertise 127.0.0.1 (tests).
    int loopback_only;
    /// Create TCP and TLS transports in addition to UDP.
    int enable_tcp_tls;
    /// Play a ring tone for incoming calls and a ringback tone for outgoing calls.
    int play_tones;
} tsip_config;

typedef struct {
    const char *display_name;        // nullable
    const char *user;                // SIP user part of the account's address of record
    const char *domain;              // SIP domain of the account's address of record
    const char *registrar;           // nullable, host[:port]; defaults to domain
    const char *realm;               // nullable, defaults to "*"
    const char *username;            // authentication user name; defaults to user
    const char *password;            // nullable
    const char *proxy;               // nullable, host[:port]; defaults to registrar when that is set
    int transport;                   // tsip_transport
    unsigned reregistration_time;    // seconds, 0 uses the PJSIP default
    int register_with_registrar;     // 0 for local (registrar-less) accounts
} tsip_account_config;

typedef struct {
    int state;                       // tsip_call_state
    int media_status;                // tsip_media_status
    int last_status_code;
    int is_incoming;
    int is_muted;
    int connect_duration;            // seconds since the call was confirmed
    char remote_info[512];
    char remote_contact[512];
    char state_text[64];
    char last_status_text[128];
} tsip_call_info;

typedef struct {
    int status_code;                 // last registration status code, 0 if none
    int is_registered;               // registration is active (expires > 0, 2xx)
    int expires;
    char status_text[128];
} tsip_account_info;

typedef struct {
    int identifier;
    char name[256];
    char driver[64];
    unsigned inputs;
    unsigned outputs;
} tsip_audio_device;

void tsip_config_default(tsip_config *config);
void tsip_account_config_default(tsip_account_config *config);

/// Creates, initializes and starts pjsua. Returns 0 on success or a pj_status_t error.
int tsip_start(const tsip_config *config, const tsip_callbacks *callbacks);
void tsip_stop(void);
int tsip_is_started(void);
/// The bound local UDP port, or 0 if not started.
unsigned tsip_local_port(void);
/// Writes a human readable description of a pj_status_t into buffer.
void tsip_error_string(int status, char *buffer, size_t size);

/// Writes a line to the PJSIP log (file and, with --verbose, stderr) at the given level (1 = error ... 5 = trace).
void tsip_log(int level, const char *message);

int tsip_account_add(const tsip_account_config *config, int *account_id);
/// Adds an account for direct IP calls (sip:user@this-host) without registration.
int tsip_account_add_local(int *account_id);
int tsip_account_remove(int account_id);
int tsip_account_set_registration(int account_id, int renew);
int tsip_account_get_info(int account_id, tsip_account_info *info);

int tsip_call_make(int account_id, const char *destination_uri, int *call_id);
int tsip_call_answer(int call_id, unsigned status_code);
int tsip_call_hangup(int call_id);
void tsip_call_hangup_all(void);
int tsip_call_hold(int call_id);
int tsip_call_unhold(int call_id);
int tsip_call_set_muted(int call_id, int muted);
int tsip_call_send_dtmf(int call_id, const char *digits);
int tsip_call_get_info(int call_id, tsip_call_info *info);
/// Returns the number of active calls.
unsigned tsip_call_count(void);


int tsip_audio_device_refresh(void);
unsigned tsip_audio_device_count(void);
int tsip_audio_device_get(unsigned index, tsip_audio_device *device);
/// Selects capture/playback devices by identifier. -1 selects the default device.
int tsip_audio_set_devices(int capture, int playback);
int tsip_audio_set_null_device(void);

#ifdef __cplusplus
}
#endif

#endif
