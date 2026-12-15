const express = require('express');
const session = require('express-session');
const path = require('path');
const { conectarDB } = require('./config/db');
const authRoutes = require('./routes/auth');

const app = express();
const PORT = 3000;

app.use(express.json());
app.use(express.urlencoded({ extended: true }));
app.use(express.static(path.join(__dirname, 'public')));

app.use(session({
    secret: 'asociacion_secret_2026',
    resave: false,
    saveUninitialized: false,
    cookie: { maxAge: 3600000 }
}));

app.use('/api', authRoutes);

app.get('/', (req, res) => {
    res.redirect('/login.html');
});

conectarDB().then(() => {
    app.listen(PORT, () => {
        console.log(`Servidor corriendo en http://localhost:${PORT}`);
        console.log(`Archivos estaticos en: ${path.join(__dirname, 'public')}`);
    });
});