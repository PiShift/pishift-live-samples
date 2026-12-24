/**
 * PiShift Live support assistant sample: the backend, in Node. Same routes and
 * behaviour as server/public/index.php:
 *
 *   GET  /                        → {"ok": true}
 *   POST /support {name}          → {url, token, room, api_url}   a customer talks to the assistant
 *   GET  /team                    → {waiting: [...]}              customers waiting for a person
 *   POST /team/{room}/join {name} → {url, token, room, api_url}   a colleague takes one over
 *
 *   POST /agent/actions           PiShift Live asks for the assistant: where is this order?
 *   POST /webhooks/pishift-live   PiShift Live says: it hands over, it left, this was said
 */
import { randomBytes, timingSafeEqual } from 'node:crypto';
import { mkdir, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { DEFAULT_URL, InvalidSignatureError, PiShiftLive, PiShiftLiveError, verifyWebhook } from '@pishift/live';

/** Stands in for your database: each order belongs to one customer. */
const ORDERS = {
    4512: { customer: 'amina', status: 'left the restaurant', arrives_in_minutes: 10 },
    4513: { customer: 'yacine', status: 'being prepared', arrives_in_minutes: 35 },
};

const env = process.env;
if (!env.PISHIFT_LIVE_KEY || env.PISHIFT_LIVE_KEY.includes('your_key')) throw new Error('Set PISHIFT_LIVE_KEY in server-node/.env.');

const apiUrl = env.PISHIFT_LIVE_URL || DEFAULT_URL;
const live = new PiShiftLive({ apiKey: env.PISHIFT_LIVE_KEY, baseUrl: apiUrl });
const role = env.SPEAKER_ROLE || 'speaker';
const transcripts = new URL('./data/transcripts/', import.meta.url);

/** Customers waiting for a person, by room. In memory: use your database. */
const waiting = new Map();

class Refusal extends Error {
    constructor(status, code, message) {
        super(message);
        Object.assign(this, { status, code });
    }
}

/** "customer-amina" → "amina": how this sample builds identities. */
const customerOf = (identity) => (identity?.startsWith('customer-') ? identity.slice(9) : null);

const ticket = ({ url, token, room }) => [200, { url, token, room, api_url: apiUrl }];

function nameIn(body) {
    let input = null;
    try {
        input = JSON.parse(body);
    } catch {
        // refused below
    }
    const name = String(input?.name ?? '').trim().toLowerCase();
    if (!/^[a-z0-9]{1,30}$/.test(name)) throw new Refusal(422, 'validation_failed', 'Type a name with letters and digits only.');
    return name;
}

function checkTeam(code = '') {
    const [given, expected] = [Buffer.from(code), Buffer.from(env.TEAM_CODE ?? '')];
    if (expected.length === 0) throw new Refusal(403, 'wrong_code', 'Set TEAM_CODE in server-node/.env.');
    if (given.length !== expected.length || !timingSafeEqual(given, expected)) throw new Refusal(403, 'wrong_code', 'That code is not right.');
}

/** What the assistant may ask. */
function answer(event) {
    if (event.action !== 'order_status') return [400, { error: 'Unknown action' }];

    // participant.identity is who is really in the room, or null when that isn't sure.
    // The order number is only what the caller said: anyone can say someone else's.
    const order = Object.hasOwn(ORDERS, event.arguments.order_number) ? ORDERS[event.arguments.order_number] : null;
    if (!order || order.customer !== customerOf(event.participant?.identity)) return [404, { error: 'This customer has no order with this number' }];

    return [200, { status: order.status, arrives_in_minutes: order.arrives_in_minutes }];
}

async function hear(event) {
    if (event.event === 'agent.handover') {
        const { room } = event.agent;
        // Tell the customer's app. Refused when the room is gone, so a late retry
        // doesn't list a customer who already left.
        await live.rooms.sendData(room, '{"type":"handover"}', { topic: 'support' });
        // Ring your colleagues here too.
        if (!waiting.has(room)) {
            waiting.set(room, { room, customer: customerOf(event.participant?.identity) ?? 'someone', reason: event.reason, summary: null, since: new Date().toISOString() });
        }
    }

    if (event.event === 'agent.transcript') {
        const { room } = event.agent;
        const { summary, messages } = event;
        // PiShift Live keeps no copy: keep it here, or don't.
        await mkdir(transcripts, { recursive: true, mode: 0o700 });
        await writeFile(new URL(`${room}.json`, transcripts), JSON.stringify({ room, customer: customerOf(event.participant?.identity), summary, messages }, null, 4));
        if (waiting.has(room)) waiting.get(room).summary = summary;
    }

    // The customer gave up waiting.
    if (event.event === 'room_finished') waiting.delete(event.room?.name);
}

async function handle(method, path, headers, body) {
    const route = `${method} ${path}`;
    const signed = () => verifyWebhook(body, headers['x-pishift-signature'], env.PISHIFT_LIVE_WEBHOOK_SECRET ?? '');

    if (route === 'GET /') return [200, { ok: true }];
    if (route === 'POST /agent/actions') return answer(signed());
    if (route === 'POST /webhooks/pishift-live') {
        await hear(signed());
        return [204];
    }

    if (route === 'POST /support') {
        const name = nameIn(body);
        // One conversation, one room.
        const room = `support-${randomBytes(6).toString('hex')}`;
        return ticket(await live.tokens.create({ room, identity: `customer-${name}`, role, name, agent: env.AGENT || 'support' }));
    }

    if (route === 'GET /team') {
        checkTeam(headers['x-team-code']);
        return [200, { waiting: [...waiting.values()] }];
    }

    const room = route.match(/^POST \/team\/(support-[0-9a-f]{12})\/join$/)?.[1];
    if (room) {
        checkTeam(headers['x-team-code']);
        const name = nameIn(body);
        if (!waiting.delete(room)) throw new Refusal(409, 'already_taken', 'A colleague answered, or the customer left.');
        return ticket(await live.tokens.create({ room, identity: `team-${name}`, role, name }));
    }

    throw new Refusal(404, 'not_found', 'No such page.');
}

createServer(async (req, res) => {
    let status, reply;
    try {
        const chunks = [];
        for await (const chunk of req) chunks.push(chunk);
        const path = new URL(req.url, 'http://localhost').pathname;
        [status, reply] = await handle(req.method, path, req.headers, Buffer.concat(chunks).toString('utf8'));
    } catch (error) {
        if (error instanceof InvalidSignatureError) status = 401;
        else if (error instanceof Refusal) status = error.status;
        // Pass PiShift Live's error code on (unknown_agent, service_disabled, …).
        else if (error instanceof PiShiftLiveError) status = error.status >= 400 ? error.status : 502;
        else {
            console.error(error);
            status = 500;
        }
        reply = { error: { code: error.code ?? 'error', message: status === 500 ? 'Something went wrong.' : error.message } };
    }
    res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(reply === undefined ? undefined : JSON.stringify(reply));
}).listen(8092, () => console.log('http://0.0.0.0:8092'));
