// Shared pieces of the trader shop menus (btd_shop, btd_shop_items).

#define BTD_SHOP_BUTTON( y, textexp, visexp, response ) \
		itemDef \
		{ \
			type ITEM_TYPE_BUTTON \
			rect 10 y 280 20 0 0 \
			style WINDOW_STYLE_FILLED \
			backcolor 0 0 0 0 \
			forecolor 1 1 1 1 \
			textscale TEXTSIZE_SMALL \
			textfont UI_FONT_NORMAL \
			textalign ITEM_ALIGN_LEFT \
			textalignx 6 \
			textaligny 16 \
			exp text( textexp ); \
			visible when( visexp ); \
			mouseEnter { setitemcolor self backcolor 1 1 1 0.15; } \
			mouseExit { setitemcolor self backcolor 0 0 0 0; } \
			action { play "mouse_click"; scriptMenuResponse response; } \
		}

#define BTD_SHOP_TEXT( y, scale, textexp, r, g, b ) \
		itemDef \
		{ \
			style WINDOW_STYLE_EMPTY \
			rect 10 y 280 20 0 0 \
			textscale scale \
			textfont UI_FONT_NORMAL \
			textalign ITEM_ALIGN_LEFT \
			textalignx 6 \
			textaligny 16 \
			forecolor r g b 1 \
			exp text( textexp ); \
			visible 1 \
			decoration \
		}

#define BTD_SHOP_WINDOW( height ) \
		itemDef \
		{ \
			rect 0 0 300 height 0 0 \
			style WINDOW_STYLE_FILLED \
			border 1 \
			bordercolor .1 .1 .1 .3 \
			backcolor 0 0 0 .6 \
			visible 1 \
			decoration \
		}
