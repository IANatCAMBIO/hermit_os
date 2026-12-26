/*
 * provider_error.h — what went wrong, in the terms macOS acts on: it tries
 * again when the server could not be reached, waits for a sign-in when that
 * is what is missing, and shows the rest at the file.
 */
#import <FileProvider/FileProvider.h>

/*
 * provider_error — the File Provider error for one of the client's.
 *
 * Inputs:
 *   error — the client's or the session's error; nil gives nil
 *   ident — the item it is about
 *
 * Output: the error to answer macOS with.
 */
NSError *provider_error(NSError *error, NSFileProviderItemIdentifier ident);

/*
 * provider_error_make — an error of File Provider's own.
 *
 * Inputs:
 *   code — which
 *   why  — a sentence for the user
 *
 * Output: the error.
 */
NSError *provider_error_make(NSFileProviderErrorCode code, NSString *why);
