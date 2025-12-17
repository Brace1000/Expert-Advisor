use actix_web::{get, post, web, App, HttpServer, Responder};
use serde::{Deserialize, Serialize};

// --- Signal POST request ---
#[derive(Deserialize)]
struct SignalRequest {
    ma_fast: f64,
    ma_slow: f64,
    rsi: f64,
    atr: f64,
    trend: i32,
}

#[derive(Serialize)]
struct SignalResponse {
    signal: i32,
}

#[post("/signal")]
async fn signal(req: web::Json<SignalRequest>) -> impl Responder {
    let mut score = 0.0;

    if req.ma_fast > req.ma_slow {
        score += 0.4;
    }

    if req.rsi > 50.0 && req.rsi < 70.0 {
        score += 0.3;
    }

    if req.atr > 0.00015 {
        score += 0.3;
    }

    let mut decision = 0;
    if score >= 0.7 {
        decision = req.trend;
    }

    web::Json(SignalResponse { signal: decision })
}

// --- Health check GET request ---
#[get("/")]
async fn index() -> impl Responder {
    "🚀 Rust Trading Engine is running!"
}

#[actix_web::main]
async fn main() -> std::io::Result<()> {
    println!("🚀 Rust Trading Engine running on http://127.0.0.1:8080");

    HttpServer::new(|| {
        App::new()
            .service(signal)  // POST /signal
            .service(index)   // GET /
    })
    .bind(("127.0.0.1", 8080))?
    .run()
    .await
}