import {test,expect} from "@playwright/test";
test("home page explains the blackout game and offers join/host entry points",async({page})=>{
 await page.goto("/");
 await expect(page.getByRole("heading",{name:/meet people/i})).toBeVisible();
 await expect(page.getByRole("link",{name:/join a game/i})).toHaveAttribute("href","/join");
 await expect(page.getByRole("link",{name:/host dashboard/i})).toHaveAttribute("href","/host");
});
test("join screen is mobile friendly and requests event code and display name",async({page})=>{
 await page.setViewportSize({width:390,height:844});
 await page.goto("/join");
 await expect(page.getByRole("heading",{name:/join the game/i})).toBeVisible();
 await expect(page.getByPlaceholder("8-character code")).toBeVisible();
 await expect(page.getByPlaceholder("Your name")).toBeVisible();
 await expect(page.getByRole("button",{name:/get my bingo card/i})).toBeVisible();
});
test("host route presents an authentication gate",async({page})=>{
 await page.goto("/host");
 await expect(page.getByRole("heading",{name:/your event, your rules/i})).toBeVisible();
 await expect(page.getByRole("heading",{name:/host sign in/i})).toBeVisible();
});
