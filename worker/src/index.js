// The Worker. Its entry may export only handlers, so the rest is in polls.js.
import { handle } from './polls.js';

export default {
  fetch: (request, env) => handle(request, env),
};
