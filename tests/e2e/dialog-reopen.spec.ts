import { expect, test } from '@playwright/test'

test('a dialog reopened before the previous close event arrives stays open', async ({ page }) => {
  await page.goto('/library')
  const create = page.getByRole('button', { name: 'Crear playlist', exact: true }).first()
  await expect(create).toBeEnabled()
  await create.click()
  const dialog = page.locator('dialog.app-dialog[open]')
  await expect(dialog).toBeVisible()
  // A late close event from the previous opening, delivered while the dialog is open again.
  await dialog.evaluate(element => element.dispatchEvent(new Event('close')))
  await page.waitForTimeout(500)
  await expect(dialog).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(dialog).toHaveCount(0)
})
