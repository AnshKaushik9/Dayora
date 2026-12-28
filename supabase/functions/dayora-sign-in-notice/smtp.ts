export type Server = { host: string; port: number; user?: string; password?: string; tls: boolean };

export const address = /^[^\s@<>"(),:;\\]{1,64}@[A-Za-z0-9.-]{1,190}$/;

/** Sends one email over an encrypted connection. Fails unless the server took it. */
export async function send(server: Server, from: string, to: string, message: string): Promise<void> {
  if (!address.test(from) || !address.test(to)) throw new Error('address');
  const open = { hostname: server.host, port: server.port };
  const connection = server.tls ? await Deno.connectTls(open) : await Deno.connect(open);
  // Closing it also ends a read that never gets an answer.
  const limit = setTimeout(() => close(), 20000);
  let closed = false;
  const close = () => {
    if (closed) return;
    closed = true;
    try {
      connection.close();
    } catch {
      // Already closed by the other side.
    }
  };
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();
  const buffer = new Uint8Array(4096);
  let received = '';

  async function answer(expected: number): Promise<void> {
    while (true) {
      // The last line of an answer has a space after its number.
      const end = received.match(/^(?:\d{3}-.*\r\n)*(\d{3}) .*\r\n/);
      if (end) {
        received = received.slice(end[0].length);
        if (Number(end[1]) !== expected) throw new Error(`smtp ${end[1]}`);
        return;
      }
      const size = await connection.read(buffer);
      if (size === null || received.length > 16384) throw new Error('smtp closed');
      received += decoder.decode(buffer.subarray(0, size), { stream: true });
    }
  }
  async function write(text: string): Promise<void> {
    let bytes = encoder.encode(text);
    while (bytes.length) bytes = bytes.subarray(await connection.write(bytes));
  }
  async function command(line: string, expected: number): Promise<void> {
    await write(line + '\r\n');
    await answer(expected);
  }

  try {
    await answer(220);
    await command(`EHLO ${from.split('@')[1]}`, 250);
    if (server.user && server.password) {
      await command('AUTH PLAIN ' + btoa(`\0${server.user}\0${server.password}`), 235);
    }
    await command(`MAIL FROM:<${from}>`, 250);
    await command(`RCPT TO:<${to}>`, 250);
    await command('DATA', 354);
    await write(message);
    await command('.', 250);
    await write('QUIT\r\n').catch(() => {});
  } finally {
    clearTimeout(limit);
    close();
  }
}
