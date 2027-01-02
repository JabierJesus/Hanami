import assert from "node:assert/strict";
import { isAllowedAdminMutationOrigin } from "./admin-origin.ts";

assert.equal(isAllowedAdminMutationOrigin("http://localhost:3000", "http://localhost:3000", "http://hanami.localhost:3000"), true);
assert.equal(isAllowedAdminMutationOrigin("http://hanami.localhost:3000", "http://localhost:3000", "http://hanami.localhost:3000"), true);
assert.equal(isAllowedAdminMutationOrigin("http://evil.example", "http://localhost:3000", "http://hanami.localhost:3000"), false);
assert.equal(isAllowedAdminMutationOrigin("http://hanami.localhost:3000", "http://localhost:3000", null), false);
assert.equal(isAllowedAdminMutationOrigin(null, "http://localhost:3000", "http://hanami.localhost:3000"), false);

console.log("admin origin tests passed");
