/*
 * game.h — Klondike solitaire rules, independent of any UI.
 *
 * A card is an id 0..51: suit * 13 + (rank - 1). Suits are ordered as the
 * Unicode "Playing Cards" block orders them: spades, hearts, diamonds, clubs.
 */
#ifndef SOLITAIRE_GAME_H
#define SOLITAIRE_GAME_H

#include <stdbool.h>
#include <stdint.h>

#define CARD_COUNT 52
#define CARD_BACK_CODEPOINT 0x1F0A0u

enum pile_id {
    PILE_STOCK,
    PILE_WASTE,
    PILE_FOUNDATION,                    /* four foundations: 2..5 */
    PILE_TABLEAU = PILE_FOUNDATION + 4, /* seven columns: 6..12 */
    PILE_COUNT = PILE_TABLEAU + 7
};

struct card {
    uint8_t id;
    bool face_up;
};

struct pile {
    int count;
    struct card cards[CARD_COUNT];
};

struct game {
    struct pile piles[PILE_COUNT];
    int waste_fan; /* cards of the last draw still on the waste, shown fanned */
    int recycles;  /* times the waste has been turned back into the stock */
};

/* Microsoft Solitaire "Standard" scoring. */
#define SCORE_FLIP 5
#define SCORE_TIME_PENALTY (-2)     /* every SCORE_TIME_PERIOD seconds */
#define SCORE_TIME_PERIOD 10

int card_rank(uint8_t id);
int card_suit(uint8_t id);
bool card_is_red(uint8_t id);
uint32_t card_codepoint(uint8_t id);

bool pile_is_foundation(int pile);
bool pile_is_tableau(int pile);

void game_shuffle(uint8_t order[CARD_COUNT]);
void game_deal(struct game *g, const uint8_t order[CARD_COUNT]);
bool game_draw(struct game *g, int draw_count);
bool game_can_move(const struct game *g, int from, int index, int to);
bool game_move(struct game *g, int from, int index, int to);
bool game_flip(struct game *g, int pile);
int game_foundation_for(const struct game *g, int from);
bool game_is_won(const struct game *g);

int score_for_move(int from, int to);
int score_for_recycle(int recycles, int draw_mode);
int score_time_bonus(int seconds);

#endif
