# bookql

GraphQL API over Binance public order books.

```
cargo run
```

Then open http://localhost:8080/graphql

```graphql
{
  orderBook(symbol: "BTCUSDT", limit: 20) {
    symbol
    lastUpdateId
    bids { price quantity }
    asks { price quantity }
  }
}
```

`GET /healthz` is the probe endpoint.
