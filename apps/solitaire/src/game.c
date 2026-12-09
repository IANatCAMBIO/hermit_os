/*
 * game.c — Klondike solitaire rules: dealing, drawing, legal moves, scoring.
 */
#include "game.h"

#include <stdlib.h>
#include <string.h>

/*
 * card_rank — rank of a card.
 *
 * Inputs:
 *   id — card id 0..51
 *
 * Output:
 *   1 (ace) .. 13 (king).
 */
int
card_rank(uint8_t id)
{
    return id % 13 + 1;
}

/*
 * card_suit — suit of a card.
 *
 * Inputs:
 *   id — card id 0..51
 *
 * Output:
 *   0 spades, 1 hearts, 2 diamonds, 3 clubs.
 */
int
card_suit(uint8_t id)
{
    return id / 13;
}

/*
 * card_is_red — whether a card is a heart or a diamond.
 *
 * Inputs:
 *   id — card id 0..51
 *
 * Output:
 *   true for hearts and diamonds, false for spades and clubs.
 */
bool
card_is_red(uint8_t id)
{
    int suit = card_suit(id);

    return suit == 1 || suit == 2;
}

/*
 * card_codepoint — Unicode playing-card character for a card. Each suit has
 * 16 slots starting after the card back (U+1F0A0); slot 12 is the knight,
 * which Klondike skips, so queen and king sit one slot further on.
 *
 * Inputs:
 *   id — card id 0..51
 *
 * Output:
 *   the codepoint, U+1F0A1 .. U+1F0DE.
 */
uint32_t
card_codepoint(uint8_t id)
{
    int rank = card_rank(id);
    int slot = rank <= 11 ? rank : rank + 1;

    return CARD_BACK_CODEPOINT + (uint32_t)(card_suit(id) * 16 + slot);
}

/*
 * pile_is_foundation — whether a pile id names one of the four foundations.
 *
 * Inputs:
 *   pile — pile id
 *
 * Output:
 *   true for PILE_FOUNDATION .. PILE_FOUNDATION + 3.
 */
bool
pile_is_foundation(int pile)
{
    return pile >= PILE_FOUNDATION && pile < PILE_TABLEAU;
}

/*
 * pile_is_tableau — whether a pile id names one of the seven tableau columns.
 *
 * Inputs:
 *   pile — pile id
 *
 * Output:
 *   true for PILE_TABLEAU .. PILE_COUNT - 1.
 */
bool
pile_is_tableau(int pile)
{
    return pile >= PILE_TABLEAU && pile < PILE_COUNT;
}

/*
 * game_shuffle — fill order with a uniformly random permutation of 0..51
 * (Fisher–Yates over arc4random_uniform).
 *
 * Inputs:
 *   order — array of CARD_COUNT ids to fill
 *
 * Output:
 *   none; order is overwritten.
 */
void
game_shuffle(uint8_t order[CARD_COUNT])
{
    for (int i = 0; i < CARD_COUNT; i++) {
        order[i] = (uint8_t)i;
    }
    for (int i = CARD_COUNT - 1; i > 0; i--) {
        int j = (int)arc4random_uniform((uint32_t)i + 1);
        uint8_t t = order[i];

        order[i] = order[j];
        order[j] = t;
    }
}

/*
 * game_deal — start a new game. Column n of the tableau gets n + 1 cards
 * with only the top one face up; the rest go face down to the stock.
 *
 * Inputs:
 *   g     — game to reset, must not be NULL
 *   order — permutation of 0..51, dealt from index 0 upward
 *
 * Output:
 *   none.
 */
void
game_deal(struct game *g, const uint8_t order[CARD_COUNT])
{
    int next = 0;

    memset(g, 0, sizeof(*g));
    for (int col = 0; col < 7; col++) {
        struct pile *p = &g->piles[PILE_TABLEAU + col];

        for (int i = 0; i <= col; i++) {
            p->cards[p->count++] = (struct card){ order[next++], i == col };
        }
    }
    while (next < CARD_COUNT) {
        struct pile *stock = &g->piles[PILE_STOCK];

        stock->cards[stock->count++] = (struct card){ order[next++], false };
    }
}

/*
 * game_draw — click on the stock. Turns up to draw_count cards onto the
 * waste, or, when the stock is empty, turns the waste back over into it.
 * The cards just turned become the waste fan; a recycle bumps g->recycles.
 *
 * Inputs:
 *   g          — game, must not be NULL
 *   draw_count — cards turned per click (1 or 3)
 *
 * Output:
 *   true if anything moved, false when stock and waste are both empty.
 */
bool
game_draw(struct game *g, int draw_count)
{
    struct pile *stock = &g->piles[PILE_STOCK];
    struct pile *waste = &g->piles[PILE_WASTE];

    if (stock->count == 0) {
        if (waste->count == 0) {
            return false;
        }
        while (waste->count > 0) {
            struct card c = waste->cards[--waste->count];

            c.face_up = false;
            stock->cards[stock->count++] = c;
        }
        g->waste_fan = 0;
        g->recycles++;
        return true;
    }
    g->waste_fan = 0;
    for (int i = 0; i < draw_count && stock->count > 0; i++) {
        struct card c = stock->cards[--stock->count];

        c.face_up = true;
        waste->cards[waste->count++] = c;
        g->waste_fan++;
    }
    return true;
}

/*
 * game_can_move — whether the cards from index to the top of pile from may
 * be moved onto pile to. Only tableau columns move more than one card; a
 * foundation takes the next card of its suit starting at the ace; a column
 * takes the next lower rank of the other colour, or a king when empty.
 *
 * Inputs:
 *   g     — game, must not be NULL
 *   from  — source pile id
 *   index — position in from of the lowest card to move
 *   to    — destination pile id
 *
 * Output:
 *   true if the move is legal.
 */
bool
game_can_move(const struct game *g, int from, int index, int to)
{
    if (from < 0 || from >= PILE_COUNT || to < 0 || to >= PILE_COUNT || from == to) {
        return false;
    }

    const struct pile *src = &g->piles[from];
    const struct pile *dst = &g->piles[to];

    if (from == PILE_STOCK || index < 0 || index >= src->count || !src->cards[index].face_up) {
        return false;
    }
    if (!pile_is_tableau(from) && index != src->count - 1) {
        return false;
    }

    uint8_t moving = src->cards[index].id;

    if (pile_is_foundation(to)) {
        if (index != src->count - 1) {
            return false;
        }
        if (dst->count == 0) {
            return card_rank(moving) == 1;
        }
        uint8_t top = dst->cards[dst->count - 1].id;
        return card_suit(top) == card_suit(moving) && card_rank(moving) == card_rank(top) + 1;
    }
    if (pile_is_tableau(to)) {
        if (dst->count == 0) {
            return card_rank(moving) == 13;
        }
        struct card top = dst->cards[dst->count - 1];
        return top.face_up && card_is_red(top.id) != card_is_red(moving) &&
               card_rank(moving) + 1 == card_rank(top.id);
    }
    return false;
}

/*
 * game_move — perform a move if legal. A face-down card left on top of the
 * source column stays face down until game_flip; taking the top waste card
 * shrinks the waste fan by one.
 *
 * Inputs:
 *   g     — game, must not be NULL
 *   from  — source pile id
 *   index — position in from of the lowest card to move
 *   to    — destination pile id
 *
 * Output:
 *   true if the move was made, false (game unchanged) if it was illegal.
 */
bool
game_move(struct game *g, int from, int index, int to)
{
    if (!game_can_move(g, from, index, to)) {
        return false;
    }

    struct pile *src = &g->piles[from];
    struct pile *dst = &g->piles[to];

    for (int i = index; i < src->count; i++) {
        dst->cards[dst->count++] = src->cards[i];
    }
    src->count = index;
    if (from == PILE_WASTE && g->waste_fan > 0) {
        g->waste_fan--;
    }
    return true;
}

/*
 * game_flip — turn over the face-down top card of a tableau column.
 *
 * Inputs:
 *   g    — game, must not be NULL
 *   pile — pile id
 *
 * Output:
 *   true if a card was turned, false if pile is not a tableau column or
 *   its top card is missing or already face up.
 */
bool
game_flip(struct game *g, int pile)
{
    struct pile *p = &g->piles[pile];

    if (!pile_is_tableau(pile) || p->count == 0 || p->cards[p->count - 1].face_up) {
        return false;
    }
    p->cards[p->count - 1].face_up = true;
    return true;
}

/*
 * game_foundation_for — the foundation that would accept the top card of a
 * pile (used for double-click).
 *
 * Inputs:
 *   g    — game, must not be NULL
 *   from — source pile id
 *
 * Output:
 *   a foundation pile id, or -1 if none accepts the card.
 */
int
game_foundation_for(const struct game *g, int from)
{
    int index = g->piles[from].count - 1;

    for (int f = PILE_FOUNDATION; f < PILE_TABLEAU; f++) {
        if (game_can_move(g, from, index, f)) {
            return f;
        }
    }
    return -1;
}

/*
 * game_is_won — whether every card is on a foundation.
 *
 * Inputs:
 *   g — game, must not be NULL
 *
 * Output:
 *   true when the four foundations hold all 52 cards.
 */
bool
game_is_won(const struct game *g)
{
    int total = 0;

    for (int f = PILE_FOUNDATION; f < PILE_TABLEAU; f++) {
        total += g->piles[f].count;
    }
    return total == CARD_COUNT;
}

/*
 * score_for_move — Standard points for moving a card between piles.
 *
 * Inputs:
 *   from — source pile id
 *   to   — destination pile id
 *
 * Output:
 *   +5 waste to tableau, +10 waste or tableau to foundation, -15
 *   foundation to tableau, 0 otherwise.
 */
int
score_for_move(int from, int to)
{
    if (pile_is_foundation(to)) {
        return from == PILE_WASTE || pile_is_tableau(from) ? 10 : 0;
    }
    if (pile_is_tableau(to)) {
        if (from == PILE_WASTE) {
            return 5;
        }
        if (pile_is_foundation(from)) {
            return -15;
        }
    }
    return 0;
}

/*
 * score_for_recycle — Standard penalty for turning the waste back over.
 * Draw One pays 100 points every time; Draw Three gets three free passes
 * through the deck and then pays 20 points per recycle.
 *
 * Inputs:
 *   recycles  — recycle count including the one being scored
 *   draw_mode — the game's draw mode, 1 or 3 (not the one-card cheat)
 *
 * Output:
 *   the score change, 0 or negative.
 */
int
score_for_recycle(int recycles, int draw_mode)
{
    if (draw_mode == 1) {
        return -100;
    }
    return recycles > 3 ? -20 : 0;
}

/*
 * score_time_bonus — Standard bonus for winning a timed game.
 *
 * Inputs:
 *   seconds — game time when the last card went home
 *
 * Output:
 *   700000 / seconds for games longer than 30 seconds, else 0.
 */
int
score_time_bonus(int seconds)
{
    return seconds > 30 ? 700000 / seconds : 0;
}
