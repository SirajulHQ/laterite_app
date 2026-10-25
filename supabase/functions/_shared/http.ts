// Consistent request/response shapes across every admin function.
//
// Success:  200  { "data": ... }
// Failure:  4xx  { "error": { "code": "forbidden", "message": "…" } }
//
// The app can switch on `error.code` without parsing prose, which matters for
// telling "you are not allowed" apart from "that phone is taken" apart from
// "the server is down".

export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export type ErrorCode =
  | 'bad_request'
  | 'unauthorized'
  | 'forbidden'
  | 'not_found'
  | 'conflict'
  | 'server_error';

const STATUS: Record<ErrorCode, number> = {
  bad_request: 400,
  unauthorized: 401,
  forbidden: 403,
  not_found: 404,
  conflict: 409,
  server_error: 500,
};

/** Thrown anywhere in a handler; `serve` turns it into the JSON shape above. */
export class ApiError extends Error {
  constructor(readonly code: ErrorCode, message: string) {
    super(message);
    this.name = 'ApiError';
  }
}

export const badRequest = (m: string) => new ApiError('bad_request', m);
export const forbidden = (m = 'Not allowed') => new ApiError('forbidden', m);
export const notFound = (m = 'Not found') => new ApiError('not_found', m);
export const conflict = (m: string) => new ApiError('conflict', m);

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

/**
 * Wraps a handler with CORS, method checking, JSON body parsing and error
 * mapping.
 *
 * Unexpected errors are logged server-side and reported to the caller as a
 * bare "Something went wrong". Echoing a Postgres error back to the client
 * would leak table and constraint names, and the app has nothing useful to do
 * with them anyway.
 */
export function serve(
  handler: (body: Record<string, unknown>, req: Request) => Promise<unknown>,
): void {
  Deno.serve(async (req: Request) => {
    if (req.method === 'OPTIONS') {
      return new Response('ok', { headers: corsHeaders });
    }

    if (req.method !== 'POST') {
      return json(
        { error: { code: 'bad_request', message: 'Use POST' } },
        400,
      );
    }

    try {
      let body: Record<string, unknown> = {};
      const raw = await req.text();
      if (raw.length > 0) {
        try {
          body = JSON.parse(raw) as Record<string, unknown>;
        } catch {
          throw badRequest('Body must be JSON');
        }
      }

      const data = await handler(body, req);
      return json({ data: data ?? null });
    } catch (err) {
      if (err instanceof ApiError) {
        return json(
          { error: { code: err.code, message: err.message } },
          STATUS[err.code],
        );
      }
      // Never log the body: create-user and reset-user-password carry a
      // password in it.
      console.error('unhandled error', err instanceof Error ? err.message : err);
      return json(
        { error: { code: 'server_error', message: 'Something went wrong' } },
        500,
      );
    }
  });
}
