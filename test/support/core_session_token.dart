/// A session token as the Fortuna core issues one: two UUIDs written without
/// dashes, 64 hex characters, with no claims inside. The core keeps only its
/// hash, in memory, until it expires or the core shuts down (fortuna-api
/// NFR-33), so a local session's token is opaque by design, not a JWT.
library;

const coreSessionToken =
    '5d61e944d2d14023bb82f359ec6fb676d858a0048dde4b99ac5886de8e11e4e3';
