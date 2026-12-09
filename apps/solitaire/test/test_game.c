/*
 * test_game.c — unit tests for the Klondike rules in game.c.
 */
#include "game.h"

#include <stdio.h>
#include <string.h>

static int failures;

#define CHECK(cond)                                                       \
    do {                                                                  \
        if (!(cond)) {                                                    \
            fprintf(stderr, "%s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #cond); \
            failures++;                                                   \
        }                                                                 \
    } while (0)

/*
 * card_id — id for a rank and suit.
 *
 * Inputs:
 *   rank — 1..13
 *   suit — 0 spades, 1 hearts, 2 diamonds, 3 clubs
 *
 * Output:
 *   card id 0..51.
 */
static uint8_t
card_id(int rank, int suit)
{
    return (uint8_t)(suit * 13 + rank - 1);
}

/*
 * put — append a card to a pile.
 *
 * Inputs:
 *   g       — game
 *   pile    — pile id
 *   id      — card id
 *   face_up — whether it shows its face
 *
 * Output:
 *   none.
 */
static void
put(struct game *g, int pile, uint8_t id, bool face_up)
{
    struct pile *p = &g->piles[pile];

    p->cards[p->count++] = (struct card){ id, face_up };
}

/*
 * test_codepoints — card ids map onto the Unicode playing-card block,
 * skipping the knight.
 *
 * Output:
 *   none; failures are counted.
 */
static void
test_codepoints(void)
{
    CHECK(card_codepoint(card_id(1, 0)) == 0x1F0A1);  /* ace of spades */
    CHECK(card_codepoint(card_id(11, 0)) == 0x1F0AB); /* jack of spades */
    CHECK(card_codepoint(card_id(12, 0)) == 0x1F0AD); /* queen of spades */
    CHECK(card_codepoint(card_id(13, 1)) == 0x1F0BE); /* king of hearts */
    CHECK(card_codepoint(card_id(10, 2)) == 0x1F0CA); /* ten of diamonds */
    CHECK(card_codepoint(card_id(13, 3)) == 0x1F0DE); /* king of clubs */
    CHECK(card_is_red(card_id(5, 1)) && card_is_red(card_id(5, 2)));
    CHECK(!card_is_red(card_id(5, 0)) && !card_is_red(card_id(5, 3)));
}

/*
 * test_deal — the deal uses every card once with the Klondike shape.
 *
 * Output:
 *   none; failures are counted.
 */
static void
test_deal(void)
{
    struct game g;
    uint8_t order[CARD_COUNT];
    bool seen[CARD_COUNT] = { false };

    game_shuffle(order);
    game_deal(&g, order);
    for (int col = 0; col < 7; col++) {
        const struct pile *p = &g.piles[PILE_TABLEAU + col];

        CHECK(p->count == col + 1);
        for (int i = 0; i < p->count; i++) {
            CHECK(p->cards[i].face_up == (i == col));
            seen[p->cards[i].id] = true;
        }
    }
    CHECK(g.piles[PILE_STOCK].count == 24);
    for (int i = 0; i < g.piles[PILE_STOCK].count; i++) {
        seen[g.piles[PILE_STOCK].cards[i].id] = true;
    }
    for (int i = 0; i < CARD_COUNT; i++) {
        CHECK(seen[i]);
    }
}

/*
 * test_draw — draw one and three, then recycle the waste in order; the
 * waste fan tracks the last draw.
 *
 * Output:
 *   none; failures are counted.
 */
static void
test_draw(void)
{
    struct game g;

    memset(&g, 0, sizeof(g));
    for (int i = 0; i < 5; i++) {
        put(&g, PILE_STOCK, (uint8_t)i, false);
    }
    CHECK(game_draw(&g, 3));
    CHECK(g.piles[PILE_STOCK].count == 2 && g.piles[PILE_WASTE].count == 3);
    CHECK(g.piles[PILE_WASTE].cards[2].id == 2 && g.piles[PILE_WASTE].cards[2].face_up);
    CHECK(g.waste_fan == 3);
    CHECK(game_draw(&g, 3));
    CHECK(g.piles[PILE_STOCK].count == 0 && g.piles[PILE_WASTE].count == 5);
    CHECK(g.waste_fan == 2); /* only two were left to turn */
    CHECK(game_draw(&g, 1)); /* recycle */
    CHECK(g.piles[PILE_STOCK].count == 5 && g.piles[PILE_WASTE].count == 0);
    CHECK(g.waste_fan == 0);
    CHECK(g.piles[PILE_STOCK].cards[4].id == 4 && !g.piles[PILE_STOCK].cards[4].face_up);
    CHECK(game_draw(&g, 1));
    CHECK(g.piles[PILE_WASTE].cards[0].id == 4);

    memset(&g, 0, sizeof(g));
    CHECK(!game_draw(&g, 1));
}

/*
 * test_moves — foundation and tableau rules, multi-card moves, flipping.
 *
 * Output:
 *   none; failures are counted.
 */
static void
test_moves(void)
{
    struct game g;
    int t0 = PILE_TABLEAU, t1 = PILE_TABLEAU + 1, t2 = PILE_TABLEAU + 2;

    memset(&g, 0, sizeof(g));
    put(&g, PILE_WASTE, card_id(1, 1), true);
    CHECK(game_foundation_for(&g, PILE_WASTE) == PILE_FOUNDATION);
    g.waste_fan = 1;
    CHECK(game_move(&g, PILE_WASTE, 0, PILE_FOUNDATION + 2));
    CHECK(g.waste_fan == 0);
    put(&g, PILE_WASTE, card_id(3, 1), true);
    CHECK(!game_can_move(&g, PILE_WASTE, 0, PILE_FOUNDATION + 2)); /* skips the 2 */

    /* t0: hidden card, black 8, red 7; t1: red 9 */
    put(&g, t0, card_id(4, 3), false);
    put(&g, t0, card_id(8, 0), true);
    put(&g, t0, card_id(7, 2), true);
    put(&g, t1, card_id(9, 1), true);
    CHECK(!game_can_move(&g, t0, 0, t1));          /* face-down */
    CHECK(!game_can_move(&g, t0, 2, t1));          /* 7 on 9 */
    CHECK(game_move(&g, t0, 1, t1));               /* 8-7 run onto 9 */
    CHECK(g.piles[t1].count == 3);
    CHECK(g.piles[t0].count == 1 && !g.piles[t0].cards[0].face_up); /* no auto-flip */
    CHECK(!game_can_move(&g, t0, 0, t2));
    CHECK(game_flip(&g, t0) && g.piles[t0].cards[0].face_up);
    CHECK(!game_flip(&g, t0));                     /* already face up */
    CHECK(!game_flip(&g, PILE_STOCK));

    CHECK(!game_can_move(&g, t1, 2, t2));          /* only kings on empty */
    put(&g, t2, card_id(13, 0), true);
    CHECK(game_can_move(&g, t2, 0, PILE_TABLEAU + 3));
    CHECK(!game_can_move(&g, t1, 1, PILE_FOUNDATION)); /* runs never go home */
    CHECK(!game_can_move(&g, PILE_STOCK, 0, t2));
}

/*
 * test_scoring — Standard scoring values.
 *
 * Output:
 *   none; failures are counted.
 */
static void
test_scoring(void)
{
    struct game g;

    CHECK(score_for_move(PILE_WASTE, PILE_TABLEAU + 3) == 5);
    CHECK(score_for_move(PILE_WASTE, PILE_FOUNDATION) == 10);
    CHECK(score_for_move(PILE_TABLEAU, PILE_FOUNDATION + 1) == 10);
    CHECK(score_for_move(PILE_FOUNDATION + 2, PILE_TABLEAU) == -15);
    CHECK(score_for_move(PILE_TABLEAU, PILE_TABLEAU + 1) == 0);
    CHECK(score_for_recycle(1, 1) == -100);
    CHECK(score_for_recycle(3, 3) == 0);
    CHECK(score_for_recycle(4, 3) == -20);
    CHECK(score_time_bonus(30) == 0);
    CHECK(score_time_bonus(100) == 7000);

    memset(&g, 0, sizeof(g));
    put(&g, PILE_WASTE, 0, true);
    CHECK(game_draw(&g, 3) && g.recycles == 1);
}

/*
 * main — run every test.
 *
 * Output:
 *   0 if all checks pass, 1 otherwise.
 */
int
main(void)
{
    test_codepoints();
    test_deal();
    test_draw();
    test_moves();
    test_scoring();
    if (failures > 0) {
        fprintf(stderr, "%d check(s) failed\n", failures);
        return 1;
    }
    printf("all tests passed\n");
    return 0;
}
