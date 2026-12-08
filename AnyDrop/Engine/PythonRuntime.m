#import "PythonRuntime.h"
#import <Python/Python.h>

static NSError *PythonError(NSString *message) {
    return [NSError errorWithDomain:@"PythonRuntime" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSError *StatusError(NSString *step, PyStatus status) {
    return PythonError([NSString stringWithFormat:@"%@: %s", step, status.err_msg ? status.err_msg : "unknown error"]);
}

/// The raised Python exception as text, with its traceback; clears it. Needs the GIL.
static NSString *TakeException(void) {
    PyObject *exception = PyErr_GetRaisedException();
    if (exception == NULL) return @"Python failed without an exception";

    NSString *text = nil;
    PyObject *traceback = PyImport_ImportModule("traceback");
    PyObject *lines = traceback ? PyObject_CallMethod(traceback, "format_exception", "O", exception) : NULL;
    PyObject *separator = PyUnicode_FromString("");
    PyObject *joined = (lines && separator) ? PyUnicode_Join(separator, lines) : NULL;
    const char *utf8 = joined ? PyUnicode_AsUTF8(joined) : NULL;
    if (utf8 != NULL) text = [NSString stringWithUTF8String:utf8];
    Py_XDECREF(joined);
    Py_XDECREF(separator);
    Py_XDECREF(lines);
    Py_XDECREF(traceback);

    if (text == nil) {
        PyErr_Clear();
        PyObject *plain = PyObject_Str(exception);
        const char *plainUtf8 = plain ? PyUnicode_AsUTF8(plain) : NULL;
        text = plainUtf8 ? [NSString stringWithUTF8String:plainUtf8] : @"Python error";
        Py_XDECREF(plain);
    }
    PyErr_Clear();
    Py_DECREF(exception);
    return text;
}

/// Starts Python the way python.org's iOS guide asks. Returns nil on success.
static NSError *StartPython(void) {
    NSString *resources = [[NSBundle mainBundle] resourcePath];
    PyPreConfig preconfig;
    PyConfig config;
    PyStatus status;

    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) return StatusError(@"Python pre-start", status);

    PyConfig_InitIsolatedConfig(&config);
    config.use_system_logger = 1;
    config.buffered_stdio = 0;
    config.write_bytecode = 0;  // the signed app bundle can't change
    config.install_signal_handlers = 1;

    wchar_t *home = Py_DecodeLocale([resources stringByAppendingPathComponent:@"python"].UTF8String, NULL);
    status = PyConfig_SetString(&config, &config.home, home);
    PyMem_RawFree(home);
    if (PyStatus_Exception(status)) {
        PyConfig_Clear(&config);
        return StatusError(@"Python home", status);
    }

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) return StatusError(@"Python start", status);

    // AnyDrop's own code (app) and its packages (app_packages) go on the import path as site folders,
    // so any .pth files in the packages work too.
    NSError *failure = nil;
    PyObject *site = PyImport_ImportModule("site");
    for (NSString *folder in @[@"app", @"app_packages"]) {
        const char *path = [resources stringByAppendingPathComponent:folder].UTF8String;
        PyObject *added = site ? PyObject_CallMethod(site, "addsitedir", "s", path) : NULL;
        if (added == NULL) {
            failure = PythonError(TakeException());
            break;
        }
        Py_DECREF(added);
    }
    Py_XDECREF(site);

    PyEval_SaveThread();  // from now on any thread may take the GIL
    return failure;
}

@implementation PythonRuntime

+ (BOOL)startWithError:(NSError **)error {
    static dispatch_once_t once;
    static NSError *failure;
    dispatch_once(&once, ^{
        failure = StartPython();
    });
    if (failure != nil && error != NULL) *error = failure;
    return failure == nil;
}

+ (NSString *)callModule:(NSString *)module
                function:(NSString *)function
                argument:(NSString *)argument
                   error:(NSError **)error {
    if (![self startWithError:error]) return nil;

    PyGILState_STATE gil = PyGILState_Ensure();
    NSString *reply = nil;
    NSString *failure = nil;
    PyObject *pyModule = PyImport_ImportModule(module.UTF8String);
    PyObject *result = pyModule ? PyObject_CallMethod(pyModule, function.UTF8String, "s", argument.UTF8String) : NULL;
    const char *utf8 = result ? PyUnicode_AsUTF8(result) : NULL;
    if (utf8 != NULL) {
        reply = [NSString stringWithUTF8String:utf8];
    } else {
        failure = TakeException();
    }
    Py_XDECREF(result);
    Py_XDECREF(pyModule);
    PyGILState_Release(gil);

    if (failure != nil && error != NULL) *error = PythonError(failure);
    return reply;
}

@end
