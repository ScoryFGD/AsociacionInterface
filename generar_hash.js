const bcrypt = require('bcryptjs');

async function generar() {
    const hash1 = await bcrypt.hash('admin123', 10);
    const hash2 = await bcrypt.hash('miembro123', 10);
    console.log('Admin:', hash1);
    console.log('Miembro:', hash2);
}
generar();