# Kora engine

A lightweight community and group-chat engine written in Elixir / Phoenix LiveView.

Kora started as a rewrite of [Campfire](https://once.com/campfire), the group chat by 37signals, and of its community fork Small Bets. The goal: the same simple, real-time chat, on a runtime that needs a fraction of the memory, and that I can plug into any product as its community space.

It runs today inside several of my products:

- **[Kwemou](https://kwemou.com)**: each family meet-up gets its own private discussion space.
- **[Patrimoware](https://patrimoware.com)**: the owners' club.

## What it does

- Rooms (open, closed, direct messages, threads), real-time messages over Phoenix Channels, presence and typing indicators
- Mentions, reactions, bookmarks, unread counters, search
- Magic-link sign-in, or single sign-on from a host product through a signed pass
- Moderators, archived rooms, room descriptions managed by the host product
- Multi-tenant: one instance per product, configured from the host
- Interface in French, English, German and Italian

## Stack

Elixir · Phoenix LiveView · PostgreSQL · Oban · Tailwind CSS · Docker

## Run it locally

```bash
mix setup
mix phx.server   # http://localhost:4000
mix test
```

## About this repository

This is the public mirror of the engine. It is updated automatically from my private working repository, without deployment scripts or internal project notes.

Built by [Ronel Kouakep](https://ronelkouakep.com) · [LinkedIn](https://www.linkedin.com/in/ronelkouakep/)
