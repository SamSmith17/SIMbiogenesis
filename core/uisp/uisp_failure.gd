class_name UispFailure
extends RefCounted

## Why a UISP connection failed, in words, with what to do about it. The
## reason codes are the service's `info.reason`.

const CANT_RESOLVE := "cant_resolve"
const CANT_CONNECT := "cant_connect"
const TLS := "tls"
const TIMEOUT := "timeout"
const HTTP_401 := "http_401"
const HTML_LOGIN := "html_login"
const JSON_BAD := "json"
const HTTP_OTHER := "http_other"
const RATE_LIMITED := "rate_limited"
const NO_ADDRESS := "no_address"
const NO_TOKEN := "no_token"

const ALL := [CANT_RESOLVE, CANT_CONNECT, TLS, TIMEOUT, HTTP_401, HTML_LOGIN, JSON_BAD,
	HTTP_OTHER, RATE_LIMITED, NO_ADDRESS, NO_TOKEN]

const WORDS := {
	CANT_RESOLVE: ["The address's name could not be found",
		"Check the address. A name like uisp.local only works on the same network."],
	CANT_CONNECT: ["Nothing answered at that address",
		"Check the address and port, and that UISP is running."],
	TLS: ["The secure connection failed",
		"If the server's certificate is self-signed, turn on \"Trust this server's certificate\"."],
	TIMEOUT: ["UISP took too long to answer",
		"It may be busy or far away; it will be tried again."],
	HTTP_401: ["The token was refused",
		"Make a new API token in UISP (Settings → Users → API tokens) and paste it here."],
	HTML_LOGIN: ["A login page came back instead of data",
		"The address may be the web page, not the API, or the token is not being accepted."],
	JSON_BAD: ["UISP's answer could not be read",
		"This UISP version may answer differently; run the shape probe and share its file."],
	HTTP_OTHER: ["UISP answered with an error",
		"Check the address; it will be tried again."],
	RATE_LIMITED: ["UISP asked us to slow down",
		"Polling backs off; raise the poll interval if it keeps happening."],
	NO_ADDRESS: ["No address", "Type the UISP server's address."],
	NO_TOKEN: ["No token", "Paste an API token from UISP."],
}


static func describe(reason: String) -> String:
	return str((WORDS.get(reason, ["Something went wrong", ""]) as Array)[0])


static func fix(reason: String) -> String:
	return str((WORDS.get(reason, ["", ""]) as Array)[1])


## Retried after a back-off? A refused token or a missing setting is not.
static func retryable(reason: String) -> bool:
	return not (reason in [HTTP_401, NO_ADDRESS, NO_TOKEN, HTML_LOGIN])


## The reason for one HTTPRequest reply.
static func classify(result: int, code: int, body_text: String) -> String:
	match result:
		HTTPRequest.RESULT_SUCCESS:
			pass
		HTTPRequest.RESULT_CANT_RESOLVE:
			return CANT_RESOLVE
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CONNECTION_ERROR, HTTPRequest.RESULT_NO_RESPONSE:
			return CANT_CONNECT
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return TLS
		HTTPRequest.RESULT_TIMEOUT:
			return TIMEOUT
		_:
			return HTTP_OTHER
	if code == 401 or code == 403:
		return HTTP_401
	if code == 429:
		return RATE_LIMITED
	if code < 200 or code >= 300:
		return HTTP_OTHER
	var t := body_text.strip_edges()
	if t.begins_with("<!") or t.to_lower().begins_with("<html"):
		return HTML_LOGIN
	return ""
