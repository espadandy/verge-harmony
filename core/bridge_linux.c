#include <napi/native_api.h>
#include <stdlib.h>
#include "_cgo_export.h"

typedef struct {
    napi_async_work work;
    napi_deferred promise;
    char *directory;
    char *request;
    char *reply;
    int32_t fd;
} Call;

static char *ReadString(napi_env env, napi_value value) {
    size_t length;
    if (napi_get_value_string_utf8(env, value, NULL, 0, &length) != napi_ok) return NULL;
    char *text = malloc(length + 1);
    if (text) napi_get_value_string_utf8(env, value, text, length + 1, &length);
    return text;
}

static void Execute(napi_env env, void *data) {
    Call *call = data;
    call->reply = Dispatch(call->directory, call->request, call->fd);
}

static void Finish(napi_env env, napi_status status, void *data) {
    Call *call = data;
    napi_value result;
    if (status == napi_ok && call->reply &&
        napi_create_string_utf8(env, call->reply, NAPI_AUTO_LENGTH, &result) == napi_ok) {
        napi_resolve_deferred(env, call->promise, result);
    } else {
        napi_get_undefined(env, &result);
        napi_reject_deferred(env, call->promise, result);
    }
    if (call->work) napi_delete_async_work(env, call->work);
    free(call->directory);
    free(call->request);
    free(call->reply);
    free(call);
}

static napi_value Invoke(napi_env env, napi_callback_info info) {
    napi_value args[3], promise, name;
    size_t count = 3;
    napi_get_cb_info(env, info, &count, args, NULL, NULL);
    Call *call = calloc(1, sizeof(Call));
    if (!call || count != 3) {
        free(call);
        napi_throw_error(env, NULL, "Invalid call");
        return NULL;
    }
    napi_create_promise(env, &call->promise, &promise);
    call->directory = ReadString(env, args[0]);
    call->request = ReadString(env, args[1]);
    napi_create_string_utf8(env, "Verge", NAPI_AUTO_LENGTH, &name);
    if (!call->directory || !call->request ||
        napi_get_value_int32(env, args[2], &call->fd) != napi_ok ||
        napi_create_async_work(env, NULL, name, Execute, Finish, call, &call->work) != napi_ok ||
        napi_queue_async_work(env, call->work) != napi_ok) {
        Finish(env, napi_generic_failure, call);
    }
    return promise;
}

static napi_value Init(napi_env env, napi_value exports) {
    napi_value invoke;
    napi_create_function(env, "invoke", NAPI_AUTO_LENGTH, Invoke, NULL, &invoke);
    napi_set_named_property(env, exports, "invoke", invoke);
    return exports;
}

static napi_module module = { .nm_version = 1, .nm_register_func = Init, .nm_modname = "verge" };

__attribute__((constructor)) static void Register(void) {
    napi_module_register(&module);
}
