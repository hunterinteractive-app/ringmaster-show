import { handleWsgHostReport } from "./handler.ts";

Deno.serve((request) => handleWsgHostReport(request));
