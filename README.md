# COAL_PROJECT_BCS_3C_25F-0713_25F-0591_25F0766
## Build and run

1. Open Command Prompt in the project folder. NASM must be installed.
2. Build the game:

   ```bat
   nasm -f bin src\mario.asm -o MARIO.COM
   ```

3. Open DOSBox and mount the project folder as drive C. Replace the example path with your project's actual folder:

   ```text
   mount c "C:\path\to\project"
   c:
   MARIO.COM
   ```
