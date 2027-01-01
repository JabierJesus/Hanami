import assert from "node:assert/strict";
import { structuredError } from "./observability.ts";

const original = console.error;
let output = "";
console.error = value => { output = String(value); };
try {
  structuredError("test", new Error("sensitive provider detail"));
} finally {
  console.error = original;
}
assert.match(output, /"error":"Error"/);
assert.doesNotMatch(output, /sensitive provider detail/);
console.log("observability redaction tests passed");
